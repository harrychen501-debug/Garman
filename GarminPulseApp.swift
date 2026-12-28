import AppKit
import SwiftUI
import Combine
import Network

@main
enum GarminPulseMain {
    @MainActor static func main() {
        // Check the signed bundle before AppModel, user defaults, BLE, OTA, or
        // any archive paths are initialized. Only packaged demo data is used.
        if CommandLine.arguments.contains("--verify-instrument") {
            guard let prompt=try? AnalysisPacket.loadInstructions(),prompt.contains("第二人称"),
                  let root=Bundle.main.resourceURL else {fputs("Instrument resources missing\n",stderr);exit(1)}
            for n in [8,10,12] {
                guard let data=try? Data(contentsOf:root.appendingPathComponent("lamps\(n).bin")),
                      data.count>=35000,data.count%35==0,
                      let table=LampFont.tables[n],table[48] != nil,table[0x5fc3] != nil else {
                    fputs("Invalid lamp font\n",stderr);exit(1)
                }
            }
            let demo=InstrumentDemo.resting
            let evidence=demo.evidence(connected:true,instructions:prompt)
            let board=YesterdayBoard.demo
            let grid=board.panel
            guard grid.pixels.count==352*YesterdayBoard.height(extra: Instrument.optionalMetrics),grid.pixels.contains(7),
                  ScanBody.render(0) != ScanBody.render(.pi/2),
                  evidence.hasEvidence,evidence.summary.contains("当前72"),!board.spots.isEmpty else {
                fputs("Instrument self-test failed\n",stderr);exit(1)
            }
            print("PASS packaged lamp fonts, geometry, demo, trends and prompt")
            return
        }
        if CommandLine.arguments.contains("--verify-localization") {
            guard L10n.verifyPackagedResources() else { fputs("Packaged localization failed\n", stderr); exit(1) }
            print("PASS packaged English, Chinese, system language and repeated switching")
            return
        }
        if CommandLine.arguments.contains("--verify-developer") {
            Task { @MainActor in
                do { try await DeveloperSelfTest.run(); print("PASS packaged local credentials, clipboard, listener and MCP authentication"); exit(0) }
                catch { fputs("Packaged developer check failed: \(error.localizedDescription)\n", stderr); exit(1) }
            }
            RunLoop.main.run(); return
        }
        if PulseLocalControl.handleCommandLine() { return }
        AppPreferences.shared.prepareSetupDefaults()
        let app = NSApplication.shared
        let delegate = PulseAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class PulseAppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let model = AppModel()
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var initialPresentationPending = false
    private var lastMenuPresentation: MenuBarPresentation?
    private var subscriptions: Set<AnyCancellable> = []
    private var connectivity:NWPathMonitor?
    private var controlObserver: NSObjectProtocol?
    private var menuAppearanceObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if PulseRuntime.isPreview { model.enablePreview() }
        model.onOpenSettings = { [weak self] _ in self?.showPopover() }
        model.onAppearanceChange = { [weak self] in self?.applyAppearance() }
        model.onShowMenu = { [weak self] in self?.showPopover() }
        model.onQuit = { NSApplication.shared.terminate(nil) }
        model.updater.canInstall = { [weak self] in self?.model.hasActiveFileOperations == false && self?.model.preview == false }
        model.updater.onConfirmation = { [weak self] in self?.showPopover() }
        controlObserver = DistributedNotificationCenter.default().addObserver(forName: PulseLocalControl.notification, object: nil, queue: .main) { [weak self] notification in
            guard let command = notification.userInfo?["command"] as? String,
                  let request = notification.userInfo?["request"] as? String, UUID(uuidString: request) != nil else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.model.preview else { return }
                if command == "recent" { self.model.syncRecentActivity() }
                else if command == "sync" { self.model.syncNow() }
                else if command == "scan" { self.model.bluetooth.beginPairing() }
                else if command == "reconnect" { self.model.bluetooth.reconnectSaved() }
                else if command == "retry-protocol" { self.model.bluetooth.retryProtocol() }
                else if command == "forget-watch" { self.model.bluetooth.forgetSavedWatch() }
                else if command == "capture-watch-requests" { self.model.bluetooth.requestCapture.start() }
                else if command == "stop-watch-capture" { self.model.bluetooth.requestCapture.stop() }
                else if command == "refresh-weather" { self.model.weather.refresh() }
                else if command == "refresh-metrics" { self.model.refreshMetricsNow() }
                else if command == "show-menu" { self.showPopover() }
                else if command == "review-storage" { self.model.openSettings(.sync); self.model.showLocalStorageReview = true }
                else if command == "connect", let rawID = notification.userInfo?["watchID"] as? String, let id = UUID(uuidString: rawID),
                        self.model.bluetooth.nearby.contains(where: { $0.id == id && $0.offersGarmin && Date().timeIntervalSince($0.lastSeen) < 45 }) { self.model.bluetooth.connect(id) }
                else { return }
                self.model.lastControlRequest = request
                self.model.writeRuntimeState()
            }
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem?.button {
            button.target = self; button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        // Child views observe their own models. The native shell coalesces only
        // its inexpensive projection; it never rebroadcasts child changes to SwiftUI.
        Publishers.MergeMany([model.objectWillChange.eraseToAnyPublisher(),
            model.bluetooth.objectWillChange.eraseToAnyPublisher(), model.cloud.objectWillChange.eraseToAnyPublisher(),
            model.uploads.objectWillChange.eraseToAnyPublisher()])
            .receive(on: RunLoop.main).throttle(for: .milliseconds(50), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] in
                guard let self else { return }
                self.refreshStatusItem()
                if self.popover?.isShown == true { self.resizeMenuPopover() }
            }.store(in: &subscriptions)
        menuAppearanceObserver = DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshStatusItem() }
        }
        refreshStatusItem()
        // Wait for the status button to be attached before anchoring the popover.
        // A dismissed pairing introduction stays dismissed across ordinary launches.
        let defaults = UserDefaults.standard
        let firstLaunch = !defaults.bool(forKey: "didWelcomeVitals")
        let firstPairing = !model.bluetooth.hasSavedWatch && !defaults.bool(forKey: "didWelcomePairing")
        if model.preview || firstLaunch || firstPairing {
            initialPresentationPending = true
            scheduleInitialPresentation()
        }
        if !model.preview {
            if model.bluetooth.hasSavedWatch {
                model.fileSyncRequested = CommandLine.arguments.contains("--cirqa-read") && !model.cloudSyncEnabled
                model.bluetooth.reconnectSaved()
            } else { model.bluetooth.beginPairing() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wokeUp), name: NSWorkspace.didWakeNotification, object: nil)
        if !model.preview && !PulseRuntime.isDevelopmentBuild {
            let monitor=NWPathMonitor()
            connectivity=monitor
            monitor.pathUpdateHandler={ [weak self] path in
                let online=path.status == .satisfied
                Task { @MainActor [weak self] in
                    await self?.model.updater.networkChanged(online)
                }
            }
            monitor.start(queue:DispatchQueue(label:"Garmean.Connectivity",qos:.utility))
            // A local timer recovers a failed or coalesced check and handles
            // always-connected Macs. The check policy gates network traffic.
            Timer.publish(every: 60, on: .main, in: .common).autoconnect()
                .sink { [weak self] _ in
                    Task { @MainActor [weak self] in await self?.model.updater.check(automatic:true) }
                }.store(in: &subscriptions)
        }
    }

    func applicationWillTerminate(_ notification:Notification) {
        connectivity?.cancel()
        connectivity=nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPopover()
        return false
    }

    private func refreshStatusItem() {
        guard let button = statusItem?.button else { return }
        if model.preview {
            button.image = nil
            button.imagePosition = .noImage
            button.title = "Garman · DEMO"
            button.toolTip = "模拟数据 · 右键退出"
            return
        }
        let selected = model.menuVisibleMetrics
        let presentation = MenuBarPresentation(readings: selected.prefix(5).map { .init(kind: $0, value: model.display($0)) },
            additionalCount: max(0, selected.count - 5), accessibilityText: model.menuAccessibilityText,
            dark: button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        guard presentation != lastMenuPresentation else { return }
        lastMenuPresentation = presentation
        button.title = ""
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.image = StatusDots.image(presentation)
        button.toolTip = presentation.accessibilityText
        button.setAccessibilityLabel(presentation.accessibilityText)
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if let destination = PulseWidgetLink.destination(url), let kind = MetricKind(rawValue: destination.metricID) {
                model.openMetric(kind, day: destination.day)
                break
            }
        }
    }

    private func makeMenuPopover() -> NSPopover {
        if let popover { return popover }
        let created = NSPopover(); created.behavior = .transient; created.delegate = self
        let controller = PulseMenuHostingController(rootView: CRTPanel(model: model, onDismiss: { [weak self] in
            self?.popover?.performClose(nil)
        },onSize: { [weak self] size in
            DispatchQueue.main.async {
                guard let self, let panel=self.popover, panel.isShown,
                      size.width>0, size.height>0, size != panel.contentSize else {return}
                panel.contentSize=size
                self.model.menuPopoverSize=size
            }
        }))
        controller.dismissMenu = { [weak self] in self?.popover?.performClose(nil) }
        controller.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        created.contentViewController = controller
        created.appearance = NSAppearance(named:.darkAqua)
        popover = created
        return created
    }

    @objc private func togglePopover(_ sender: Any?) {
        initialPresentationPending = false
        if NSApp.currentEvent?.type == .rightMouseUp, let button=statusItem?.button {
            popover?.performClose(nil)
            let menu=NSMenu()
            let quit=menu.addItem(withTitle:"退出 Garman",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
            quit.target=NSApp
            menu.popUp(positioning:nil,at:NSPoint(x:0,y:0),in:button)
            return
        }
        if let popover, popover.isShown { popover.performClose(sender) }
        else { showPopover() }
    }

    // AppKit can attach the status button several run-loop turns after launch.
    // Stop immediately once the user interacts or a presentation succeeds.
    private func scheduleInitialPresentation(attempts: Int = 20) {
        guard attempts > 0 else { initialPresentationPending = false; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.initialPresentationPending else { return }
            self.showPopover()
            if self.initialPresentationPending {
                self.scheduleInitialPresentation(attempts: attempts - 1)
            }
        }
    }

    private func showPopover() {
        guard let button = statusItem?.button, button.window != nil, !button.bounds.isEmpty else { return }
        let popover = makeMenuPopover()
        guard !popover.isShown else { return }
        resizeMenuPopover()
        if !NSApp.isActive { NSApp.activate() }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if popover.isShown { initialPresentationPending = false }
        popover.contentViewController?.view.window?.title = "Garman Menu"
    }

    func popoverDidShow(_ notification: Notification) {
        initialPresentationPending = false
        guard let popover, popover.isShown else { return }
        model.menuPopoverSize = popover.contentSize
        model.menuPresented = true
        model.writeRuntimeState()
        if !model.preview {
            UserDefaults.standard.set(true, forKey: "didWelcomeVitals")
            if !model.bluetooth.hasSavedWatch {
                UserDefaults.standard.set(true, forKey: "didWelcomePairing")
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, let popover = self.popover, popover.isShown,
                  let view = popover.contentViewController?.view else { return }
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            self.captureShowcase(view)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        initialPresentationPending = false
        model.menuPresented = false
        model.writeRuntimeState()
    }

    private func resizeMenuPopover() {
        guard let popover, let view = popover.contentViewController?.view else { return }
        view.layoutSubtreeIfNeeded()
        let size = view.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        if abs(popover.contentSize.width - size.width) > 1 || abs(popover.contentSize.height - size.height) > 1 {
            popover.contentSize = size
        }
        model.menuPopoverSize = popover.contentSize
    }

    private func captureShowcase(_ view: NSView) {
        guard model.preview, view.bounds.width > 0, view.bounds.height > 0,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 3), pixelsHigh: Int(view.bounds.height * 3), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        bitmap.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        if let data = bitmap.representation(using: .png, properties: [:]) {
            try? GarminPrivateFile.write(data, to: AppPaths.directory("Showcase").appendingPathComponent("Garmean-popup.png"))
        }
    }

    @objc private func wokeUp() { model.resumeAfterWake() }

    private func applyAppearance() {
        popover?.appearance = NSAppearance(named: .darkAqua)
        refreshStatusItem()
    }
}

/// A single template lets the menu bar tint both symbols and numbers, including
/// when the item is selected. Keep the panel's original lamp artwork and font.
private enum StatusDots {
    static func icon(_ kind: MetricKind) -> [Int] {
        let panel = Instrument.metricIcons
        let key = kind.rawValue.lowercased()
        if key.contains("heartrate") { return panel[0] }
        if key.contains("respiration") { return panel[1] }
        if key.hasPrefix("hrv") { return panel[2] }
        if key.contains("spo2") { return panel[3] }
        if key.contains("bodybattery") {
            return [0b111111110, 0b100000010, 0b101110011, 0b101110011,
                    0b101110011, 0b100000010, 0b111111110]
        }
        if key.contains("stress") { return panel[5] }
        if key.contains("step") { return [96,240,240,99,15,111,102,0,6] }
        if key.contains("calories") { return [8,24,56,114,246,238,198,108,56] }
        if key.contains("floor") { return [7,4,4,28,16,112,64,448,0] }
        if key.contains("sleep") { return [28,48,96,96,98,51,31,14] }
        if kind.group == .solar { return [16,130,56,68,325,68,56,130,16] }
        switch key {
        case "activetime", "daily.sedentaryseconds": return [56,16,125,130,146,154,130,124]
        case "trainingreadiness": return [16,16,56,511,254,124,108,198,130]
        case "daily.totaldistancemeters": return [0,0,68,130,511,130,68]
        default: return [56,56,16,122,148,48,72,136,264]
        }
    }

    // Reserve the normal range in advance. Receiving a first reading or
    // crossing 99 → 100 must not shift the other metrics. Never truncate.
    static func columns(_ kind: MetricKind) -> Int {
        switch kind.rawValue {
        case "steps", "daily.dailyStepGoal": return 34
        case "hrv", "calories": return 28
        case "solarIntensity": return 34
        case "daily.totalDistanceMeters": return 28
        default: return 18 + (kind.definition.decimals == 0 ? 0 : 4 + 6 * (kind.definition.decimals - 1))
        }
    }

    static func image(_ menu: MenuBarPresentation) -> NSImage {
        var lamps = [CGPoint]()
        var x = 0
        func plot(_ rows: [Int], width: Int) {
            for (j, row) in rows.enumerated() {
                for i in 0..<width where row & (1 << (width-1-i)) != 0 {
                    lamps.append(CGPoint(x: x+i, y: j + (9-rows.count)/2))
                }
            }
            x += width
        }
        func number(_ value: String, minimum: Int) {
            let text = value.isEmpty ? "—" : value
            let font = text.contains(where: { $0.isLetter }) ? 10 : 12
            let glyphs = text.map { character -> [UInt8] in
                // Follow locale formatting, including comma/period and grouping.
                let code: UInt16
                if let digit = character.wholeNumberValue, (0...9).contains(digit) {
                    code = UInt16(48 + digit)
                } else if character.isWhitespace { code = 32 }
                else if character == "−" { code = 45 }
                else if character == "٫" { code = 46 }
                else if character == "٬" { code = 44 }
                else { code = character.utf16.first ?? 63 }
                return LampFont.glyph(code, font)
            }
            let width = glyphs.reduce(0) { $0 + Int($1[0]) }
            let extra = max(0, minimum - width)
            x += min(1, extra / 2)
            for g in glyphs {
                for i in 1..<g.count where g[i] != 0 {
                    for bit in 0..<8 where g[i] & (128 >> bit) != 0 {
                        lamps.append(CGPoint(x: x + (i-1)%2*8 + bit, y: (i-1)/2 - (font == 12 ? 2 : 1)))
                    }
                }
                x += Int(g[0])
            }
            x += extra - min(1, extra / 2)
        }
        for item in menu.readings {
            if x > 0 { x += 3 }
            plot(icon(item.kind), width: 9)
            x += 2
            number(item.value, minimum: columns(item.kind))
        }
        if menu.additionalCount > 0 {
            x += 2
            number("+\(menu.additionalCount)", minimum: 0)
        }
        if x == 0 {
            // The empty selection still has a clickable pulse trace.
            plot([512,512,1280,1288,30999,144,160,64,64], width: 15)
        }
        let points = lamps
        let pitch: CGFloat = 1.5
        let size = NSSize(width: ceil(CGFloat(x) * pitch), height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let dots = CGMutablePath()
            for p in points {
                let dot = CGRect(x: rect.minX + p.x*pitch, y: rect.minY + 2 + (8-p.y)*pitch,
                                 width: pitch, height: pitch)
                dots.addEllipse(in: dot.insetBy(dx: 0.06, dy: 0.06))
            }
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.addPath(dots)
            ctx.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }
}
