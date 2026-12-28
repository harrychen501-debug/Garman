import AppKit
import SwiftUI

/// Only horizontal events over the instrument go to the date rail. Vertical
/// scrolling in the report and keyboard navigation in other windows stay local.
@MainActor
struct PanelSwipe: NSViewRepresentable {
  let move: (Bool) -> Void
  func makeNSView(context: Context) -> Receiver { Receiver(frame: .zero) }
  func updateNSView(_ view: Receiver, context: Context) { view.move = move }
  static func dismantleNSView(_ view: Receiver, coordinator: ()) { view.detach() }

  final class Receiver: NSView {
    var move: ((Bool) -> Void)?
    private var monitor: Any?
    private var delta: CGFloat = 0
    private var last: TimeInterval = -1
    private var lockedUntil: TimeInterval = -1

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func detach() {
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
    }
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      detach()
      guard window != nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown]) {
        [weak self] event in
        guard let self, let window = self.window, window === event.window,
          window.isVisible, !self.isHiddenOrHasHiddenAncestor
        else { return event }
        if event.type == .keyDown {
          if let editor = window.firstResponder as? NSTextView {
            // An accessory app has no Edit menu. Leave text navigation and
            // input method composition to AppKit, forwarding only standard edits.
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if flags == .command {
              switch event.charactersIgnoringModifiers?.lowercased() {
              case "a": editor.selectAll(nil)
              case "c": editor.copy(nil)
              case "v": editor.paste(nil)
              case "x": editor.cut(nil)
              case "z": editor.undoManager?.undo()
              default: return event
              }
              return nil
            }
            return event
          }
          guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
            event.keyCode == 123 || event.keyCode == 124
          else { return event }
          self.move?(event.keyCode == 123)
          return nil
        }
        guard self.bounds.contains(self.convert(event.locationInWindow, from: nil)),
          abs(event.scrollingDeltaX) > max(0.5, abs(event.scrollingDeltaY) * 1.4)
        else { return event }
        guard event.momentumPhase.isEmpty, event.timestamp >= self.lockedUntil else { return nil }
        let dx = event.scrollingDeltaX * (event.hasPreciseScrollingDeltas ? 1 : 16)
        if event.phase.contains(.began) || event.timestamp - self.last > 0.26 || dx * self.delta < 0
        {
          self.delta = 0
        }
        self.delta += dx
        self.last = event.timestamp
        if abs(self.delta) > 42 {
          self.move?(self.delta > 0)
          self.delta = 0
          self.lockedUntil = event.timestamp + 0.45
        }
        return nil
      }
    }
  }
}
