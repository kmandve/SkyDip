import AppKit
import SwiftUI

package struct FloatingBarDragHandle: NSViewRepresentable {
    var onMove: (CGPoint) -> Void

    package init(onMove: @escaping (CGPoint) -> Void) { self.onMove = onMove }

    package func makeNSView(context: Context) -> Handle {
        let handle = Handle()
        let tip = String(localized: "Drag to move the floating bar")
        handle.toolTip = tip
        handle.setAccessibilityElement(true)
        handle.setAccessibilityRole(.handle)
        handle.setAccessibilityLabel(tip)
        handle.onMove = onMove
        return handle
    }

    package func updateNSView(_ nsView: Handle, context: Context) {
        nsView.onMove = onMove
    }

    package final class Handle: NSView {
        private static let icon = NSImage(systemSymbolName: "circle.grid.2x2.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [.secondaryLabelColor]))
        private var dragOffset: CGPoint?
        private var originalOrigin: CGPoint?
        var onMove: ((CGPoint) -> Void)?

        package override var mouseDownCanMoveWindow: Bool { false }

        package override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        package override func draw(_ dirtyRect: NSRect) {
            guard let icon = Self.icon else { return }
            let rect = CGRect(x: bounds.midX - 6, y: bounds.midY - 6, width: 12, height: 12)
            icon.draw(in: rect)
        }

        package override func mouseDown(with event: NSEvent) {
            dragOffset = event.locationInWindow
            originalOrigin = window?.frame.origin
        }

        package override func mouseDragged(with event: NSEvent) {
            guard let window, let dragOffset else { return }
            let location = window.convertPoint(toScreen: event.locationInWindow)
            window.setFrameOrigin(CGPoint(x: location.x - dragOffset.x, y: location.y - dragOffset.y))
        }

        package override func mouseUp(with event: NSEvent) {
            if let origin = window?.frame.origin, let originalOrigin, origin != originalOrigin {
                onMove?(origin)
            }
            dragOffset = nil
            originalOrigin = nil
        }

        package override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }
    }
}
