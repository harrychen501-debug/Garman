// MARK: - Sources/GarminBar/UI/NavigationWindowPolicy.swift

import AppKit

@MainActor enum NavigationWindowPolicy {
    static func allowsNavigation(key: NSWindow?, main: NSWindow?, preferences: NSWindow?, modal: NSWindow?) -> Bool {
        guard modal == nil else { return false }
        // Once a sheet becomes key it has a sheetParent, not an attachedSheet.
        // Also inspect owner windows while focus is moving into or out of a sheet.
        return ![key, main, preferences].compactMap { $0 }.contains {
            $0.sheetParent != nil || $0.attachedSheet != nil
        }
    }
}

// MARK: - Sources/GarminBar/UI/WebScrollAppearance.swift

import WebKit

extension WKWebViewConfiguration {
    /// Hide page and nested-container indicators without changing overflow or input handling.
    func hideScrollIndicators() {
        userContentController.addUserScript(WKUserScript(source: """
            (() => {
                const style = document.createElement('style');
                style.textContent = `
                    * { scrollbar-width: none !important; }
                    ::-webkit-scrollbar { display: none !important; width: 0 !important; height: 0 !important; }
                `;
                (document.head || document.documentElement).appendChild(style);
            })();
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
    }
}

// MARK: - Sources/GarminBar/UI/ScrollPositionKeeper.swift

import SwiftUI
import AppKit

/// Read the enclosing native scroll view so list and detail offsets stay independent.
struct ScrollPositionKeeper: NSViewRepresentable {
    let positions: ScrollPositions
    let key: String
    func makeNSView(context: Context) -> Probe { Probe(positions: positions, key: key) }
    func updateNSView(_ view: Probe, context: Context) {}
    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.stop() }
    final class Probe: NSView {
        let positions: ScrollPositions
        let key: String
        weak var scroll: NSScrollView?
        var observer: NSObjectProtocol?
        var ready = false
        var stopped = false
        init(positions: ScrollPositions, key: String) { self.positions = positions; self.key = key; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in self?.attach() }
        }
        func attach() {
            guard !stopped, scroll == nil, let scroll = enclosingScrollView else { return }
            self.scroll = scroll
            scroll.contentView.postsBoundsChangedNotifications = true
            DispatchQueue.main.async { [weak self, weak scroll] in
                guard let self, let scroll, !self.stopped else { return }
                scroll.window?.contentView?.layoutSubtreeIfNeeded()
                let maxY = max(0, (scroll.documentView?.bounds.height ?? 0) - scroll.contentView.bounds.height)
                let y = min(maxY, max(0, self.positions.offsets[self.key] ?? 0))
                scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
                scroll.reflectScrolledClipView(scroll.contentView)
                self.ready = true
                self.observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.save() }
                }
            }
        }
        func save() {
            guard ready, !stopped, let scroll else { return }
            positions.offsets[key] = max(0, scroll.contentView.bounds.origin.y)
        }
        func stop() {
            // Bounds notifications saved the user's offset; a teardown layout may now be zero.
            stopped = true
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
        }
    }
}

// MARK: - Sources/GarminBar/UI/MainWindowShell.swift

import AppKit
import SwiftUI

/// One native window shell shared by the application and the CI window fixture.
@MainActor
final class PulseSettingsWindow: NSWindow, NSWindowDelegate {
    var onPreviewSnapshot: (() -> Void)?
    var restoresAccessoryOnClose = false

    static func title(for model: AppModel) -> String {
        let page = model.detailMetric.map { L10n.text($0.title) }
            ?? (model.page == .settings ? L10n.text("常规设置") : model.page.title)
        return page
    }

    static func make(model: AppModel) -> PulseSettingsWindow {
        let window = PulseSettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 1020, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = title(for: model)
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = false
        window.toolbarStyle = .unified
        window.collectionBehavior = [.fullScreenPrimary]
        window.backgroundColor = NSColor(PulseTheme.background)
        window.minSize = NSSize(width: 760, height: 600)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsRootView(model: model))
        window.delegate = window
        window.restoresAccessoryOnClose = !model.preview
        return window
    }

    func presentMainWindow() {
        NSApp.setActivationPolicy(.regular)
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        if restoresAccessoryOnClose { NSApp.setActivationPolicy(.accessory) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers == .command, event.charactersIgnoringModifiers == "s", let onPreviewSnapshot {
            onPreviewSnapshot(); return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
