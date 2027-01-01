import AppKit
import CoreText
import SwiftUI
import Combine
import Network

@main
enum GarminPulseMain {
    @MainActor static func main() {
        // Process-only registration also covers launching the binary from Terminal.
        if let root = Bundle.main.resourceURL {
            for n in [8,10] {
                let name = "GarmanMatrix\(n)-Regular"
                let size = CGFloat(n) * 1.5
                if NSFont(name: name, size: size) == nil {
                    let file = root.appendingPathComponent("Fusion/10/\(name).ttf")
                    CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
                }
                if CommandLine.arguments.contains("--verify-instrument") {
                    guard let font = NSFont(name: name, size: size), font.fontName == name,
                          abs(("睡眠" as NSString).size(withAttributes: [.font: font]).width - 2*size) < 0.1 else {
                        fputs("Invalid conversation font\n",stderr);exit(1)
                    }
                }
            }
        }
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
                  ScanBody.render(0).contains(where:{$0>>3==2}),
                  !ScanBody.render(.pi).contains(where:{$0>>3==2}),
                  ScanBody.render(0) != ScanBody.render(0,expansion:1),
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
        if model.preview && PulseRuntime.isDevelopmentBuild && CommandLine.arguments.contains("--render-preview") {
            renderPreviewOnly()
            return
        }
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
                else if command == "check-button-settings" {
                    self.model.bluetooth.checkButtonSettings { [weak self] in self?.model.writeRuntimeState() }
                }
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
            ProfileSources.shared.attach(model)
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
        ProfileSources.shared.detach()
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
        let presentation = MenuBarPresentation(readings: selected.prefix(5).map { .init(kind: $0, value: model.menuReading($0)) },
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
        },onPin:{ [weak self] stay in
            self?.popover?.behavior = stay ? .applicationDefined : .transient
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
            let updates=menu.addItem(withTitle:model.updater.installable ? "查看可用更新…":"检查更新…",
                                     action:#selector(showUpdates(_:)),keyEquivalent:"")
            updates.target=self
            menu.addItem(.separator())
            let quit=menu.addItem(withTitle:"退出 Garman",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
            quit.target=NSApp
            menu.popUp(positioning:nil,at:NSPoint(x:0,y:0),in:button)
            return
        }
        if let popover, popover.isShown { popover.performClose(sender) }
        else { showPopover() }
    }

    @objc private func showUpdates(_ sender:Any?) {
        DispatchQueue.main.async { [weak self] in
            guard let self else{return}
            self.model.requestedUpdatePane=true
            self.showPopover()
            if !self.model.preview && !self.model.updater.installable {
                Task { @MainActor [weak self] in await self?.model.updater.check() }
            }
        }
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

    // Deterministic component snapshot for tests, including small displays.
    // No status item, real identifiers, BLE session or outbound traffic.
    private func renderPreviewOnly() {
        model.menuPresented=true
        model.requestedUpdatePane=CommandLine.arguments.contains("--update-showcase")
        let controller=PulseMenuHostingController(rootView:CRTPanel(model:model,onDismiss:{}))
        let size=controller.view.fittingSize
        guard size.width>0,size.height>0 else { exit(4) }
        let window=NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:.borderless,backing:.buffered,defer:false)
        window.appearance=NSAppearance(named:.darkAqua)
        window.contentViewController=controller
        controller.view.frame=NSRect(origin:.zero,size:size)
        controller.view.layoutSubtreeIfNeeded()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { [self,window,controller] in
            captureReadyPreview(window, controller, remaining:180)
        }
    }

    private func captureReadyPreview(_ window:NSWindow,_ controller:PulseMenuHostingController,remaining:Int) {
        let args=CommandLine.arguments
        let editor=["basics","habits","health","sources"].contains { args.contains("--\($0)-showcase") }
        if args.contains("--profile-showcase"),!editor,!model.previewProfileRendered {
            guard remaining>0 else {exit(5)}
            DispatchQueue.main.asyncAfter(deadline:.now()+0.1) { [self,window,controller] in
                captureReadyPreview(window,controller,remaining:remaining-1)
            }
            return
        }
        let view=controller.view
        view.frame=NSRect(origin:.zero,size:view.fittingSize)
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        model.menuPopoverSize=view.bounds.size
        model.writeRuntimeState()
        withExtendedLifetime(window) {captureShowcase(view)}
        exit(0)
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

// The icon and the digits are drawn together, in one coordinate system.
// Five rows of 2 pt cells reduce total height while keeping each dot larger.
private enum StatusDots {
    struct Glyph {
        let width: Int
        let rows: [Int]
        init(_ width: Int, _ rows: [Int]) { self.width = width; self.rows = rows }
    }
    static let digits = [
        [7,5,5,5,7], [2,6,2,2,7], [7,1,7,4,7], [7,1,7,1,7], [5,5,7,1,1],
        [7,4,7,1,7], [7,4,7,5,7], [7,1,2,2,2], [7,5,7,5,7], [7,5,7,1,7]
    ]
    static func icon(_ kind: MetricKind) -> Glyph {
        let key = kind.rawValue.lowercased()
        if key.contains("heartrate") {return Glyph(5,[10,31,31,14,4])}
        if key.contains("bodybattery") {return Glyph(5,[2,6,12,31,6,12,8])}
        if key.contains("respiration") {return Glyph(7,[8,42,93,119,99])}
        if key.hasPrefix("hrv") {return Glyph(7,[16,20,85,42,8])}
        if key.contains("spo2") {return Glyph(5,[4,14,27,31,14])}
        if key.contains("stress") {return Glyph(7,[28,34,69,73,8])}
        if key.contains("step") {return Glyph(5,[24,27,3,16,1])}
        if key.contains("calories") {return Glyph(5,[4,14,15,27,14])}
        if key.contains("floor") {return Glyph(5,[1,3,7,15,31])}
        if kind.group == .solar {return Glyph(5,[21,14,31,14,21])}
        switch key {
        case "activetime", "daily.dailystepgoal": return Glyph(5,[14,21,23,17,14])
        case "trainingreadiness": return Glyph(5,[4,31,14,10,17])
        case "daily.totaldistancemeters": return Glyph(7,[0,34,127,34,0])
        case "sunlightminutes": return Glyph(5,[6,12,24,28,14])
        default: return Glyph(5,[4,10,17,10,4])
        }
    }
    static func glyph(_ c:Character) -> Glyph {
        if let n = c.wholeNumberValue,(0...9).contains(n) {return Glyph(3, digits[n])}
        switch c {
        case "—","–","−","-":return Glyph(3,[0,0,7,0,0])
        case "+":return Glyph(3,[0,2,7,2,0])
        case ".","٫":return Glyph(1,[0,0,0,0,1])
        case ",","٬":return Glyph(1,[0,0,0,1,1])
        case _ where c.isWhitespace:return Glyph(1,[0,0,0,0,0])
        default:
            let g = LampFont.glyph(c.utf16.first ?? 63, 8)
            var rows=[Int]()
            for off in stride(from:1,to:g.count-1,by:2) {
                rows.append((Int(g[off]) << 8 | Int(g[off+1])) >> max(0,16-Int(g[0])))
            }
            while rows.last == 0 {rows.removeLast()}
            while rows.first == 0 {rows.removeFirst()}
            return Glyph(max(1,Int(g[0])-1), rows.map{$0 >> 1})
        }
    }
    static func columns(_ kind:MetricKind)->Int {
        let decimals=kind.definition.decimals
        switch kind.rawValue {
        case "steps","daily.dailyStepGoal":return 25
        case "hrv","calories","daily.totalDistanceMeters":return 21
        default:return 11 + (decimals == 0 ? 0 : 2+4*decimals)
        }
    }
    static func layout(_ menu:MenuBarPresentation)->(dots:[CGPoint],width:Int) {
        var dots=[CGPoint](), x=0
        func plot(_ g:Glyph){
            for (j,row) in g.rows.enumerated() {
                for i in 0..<g.width where row & (1 << (g.width-1-i)) != 0 {
                    dots.append(CGPoint(x:x+i,y:j+(9-g.rows.count)/2))
                }
            }
            x+=g.width
        }
        func number(_ text:String,_ minimum:Int){
            let glyphs=(text.isEmpty ? "—" : text).map(glyph)
            let first=x
            for (i,g) in glyphs.enumerated(){ if i>0 {x+=1};plot(g) }
            x=max(first+minimum,x)
        }
        for item in menu.readings {
            if x>0 { x+=3 }
            plot(icon(item.kind))
            x+=2
            number(item.value,columns(item.kind))
        }
        if menu.additionalCount>0 {x+=2;number("+\(menu.additionalCount)",0)}
        if x==0 {plot(Glyph(9,[32,40,427,20,4]))}
        return (dots,x)
    }
    static func image(_ menu: MenuBarPresentation) -> NSImage {
        let grid=layout(menu)
        let pitch:CGFloat=2
        let diameter:CGFloat=1.78
        let image=NSImage(size:NSSize(width:CGFloat(grid.width)*pitch,height:9*pitch),flipped:false){ rect in
            guard let ctx=NSGraphicsContext.current?.cgContext else{return false}
            let path=CGMutablePath()
            for p in grid.dots {
                let box=CGRect(x:rect.minX+p.x*pitch,y:rect.minY+(8-p.y)*pitch,width:pitch,height:pitch)
                let margin=(pitch-diameter)/2
                path.addEllipse(in:box.insetBy(dx:margin,dy:margin))
            }
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.addPath(path);ctx.fillPath()
            return true
        }
        image.isTemplate=true
        return image
    }
}
