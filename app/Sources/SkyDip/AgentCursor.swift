import AppKit
import MiniSkydiveKit
import QuartzCore

/// Quartz uses top-left coordinates relative to the main display. Keep the
/// arrow tip on the actual input, even near a corner of a secondary screen.
struct CursorLayout: Equatable {
    let frame: CGRect
    let tip = CGPoint(x: 108, y: 56)
    let badge: CGRect
    let left: Bool
    let above: Bool

    init?(quartz: CGPoint, screens: [CGRect]) {
        guard quartz.x.isFinite, quartz.y.isFinite, let main = screens.first else { return nil }
        let p = CGPoint(x: quartz.x, y: main.maxY - quartz.y)
        guard let screen = screens.first(where: {
            p.x >= $0.minX && p.x < $0.maxX && p.y <= $0.maxY && p.y > $0.minY
        }) else { return nil }
        left = p.x > screen.maxX - 102
        above = p.y < screen.minY + 52
        frame = CGRect(x: p.x - tip.x, y: p.y - tip.y, width: 216, height: 112)
        badge = CGRect(x: tip.x + (left ? -94 : 13), y: tip.y + (above ? 17 : -39), width: 81, height: 22)
    }
}

@MainActor
final class CursorMark: NSView {
    var layoutInfo: CursorLayout?
    var kind: SkyDipDispatch.Kind = .press
    private let tint = NSColor(srgbRed: 0.23, green: 0.24, blue: 0.91, alpha: 1)
    private var symbol: String {
        switch kind {
        case .key, .edit: return "pencil"
        case .doubleClick: return "2.circle"
        case .rightClick: return "contextualmenu.and.cursorarrow"
        case .hover: return "eye"
        case .scroll: return "arrow.up.arrow.down"
        case .focus: return "character.cursor.ibeam"
        case .drag: return "arrow.up.and.down.and.arrow.left.and.right"
        case .select: return "scope"
        case .press: return "cursorarrow.click"
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let pos = layoutInfo, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 4,
                      color: NSColor.black.withAlphaComponent(0.34).cgColor)
        ctx.setFillColor(tint.cgColor)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        ctx.addPath(CGPath(roundedRect: pos.badge, cornerWidth: 11, cornerHeight: 11, transform: nil))
        ctx.drawPath(using: .fillStroke)
        ctx.translateBy(x: pos.tip.x, y: pos.tip.y)
        ctx.scaleBy(x: pos.left ? -1.05 : 1.05, y: pos.above ? -1.05 : 1.05)
        ctx.translateBy(x: 0, y: -34)
        ctx.setLineWidth(1.8)
        ctx.setLineJoin(.round)
        ctx.addPath(CompanionPointer.path())
        ctx.drawPath(using: .fillStroke)
        ctx.restoreGState()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: NSColor.white
        ]
        let title = "SkyDip" as NSString
        let size = title.size(withAttributes: attrs)
        let x = pos.badge.midX - (size.width + 17) / 2
        title.draw(at: CGPoint(x: x + 17, y: pos.badge.midY - size.height / 2), withAttributes: attrs)
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            .applying(.init(paletteColors: [.white]))
        if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            let scale = 13 / max(1, icon.size.width, icon.size.height)
            let w = icon.size.width * scale, h = icon.size.height * scale
            icon.draw(in: CGRect(x: x + 6.5 - w / 2, y: pos.badge.midY - h / 2, width: w, height: h))
        }
    }

    func pulse() {
        guard let tip = layoutInfo?.tip, let layer else { return }
        let circle = CAShapeLayer()
        circle.frame = CGRect(x: tip.x - 19, y: tip.y - 19, width: 38, height: 38)
        circle.path = CGPath(ellipseIn: circle.bounds, transform: nil)
        circle.fillColor = nil
        circle.strokeColor = tint.cgColor
        circle.lineWidth = 2.5
        let zoom = CABasicAnimation(keyPath: "transform.scale")
        zoom.fromValue = 0.22
        zoom.toValue = 1
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [zoom, fade]
        group.duration = 0.31
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { circle.removeFromSuperlayer() }
        layer.addSublayer(circle)
        circle.add(group, forKey: "press")
        CATransaction.commit()
    }
}

@MainActor
final class AgentCursor {
    let panel = CompanionPointer.panel()
    let mark = CursorMark(frame: .zero)
    private var dismissal: Task<Void, Never>?

    init() {
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        panel.ignoresMouseEvents = true
        panel.sharingType = .none
        panel.isReleasedWhenClosed = false
        mark.setAccessibilityElement(false)
        mark.wantsLayer = true
        panel.contentView = mark
    }

    func show(_ point: CGPoint, kind: SkyDipDispatch.Kind) {
        let screens = NSScreen.screens.map(\.frame)
        guard let layout = CursorLayout(quartz: point, screens: screens) else { hide(); return }
        dismissal?.cancel()
        if mark.kind != kind || mark.layoutInfo?.badge != layout.badge {
            mark.kind = kind
            mark.needsDisplay = true
        }
        mark.layoutInfo = layout
        if panel.frame != layout.frame { panel.setFrame(layout.frame, display: false) }
        if !panel.isVisible { panel.orderFrontRegardless() }
        if [.press, .doubleClick, .rightClick, .select].contains(kind),
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { mark.pulse() }
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1350))
            if !Task.isCancelled { self?.hide() }
        }
    }

    func hide() {
        dismissal?.cancel()
        dismissal = nil
        mark.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        mark.layoutInfo = nil
        if panel.isVisible { panel.orderOut(nil) }
    }
}
