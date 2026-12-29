import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Explicit, reviewed user instructions only. Points are local to the top
/// left of the window, including its title bar. Model actions have no mapping.
public enum SkyDipGesture: Equatable, Sendable {
    case hover(CGPoint), rightClick(CGPoint), doubleClick(CGPoint)
    case drag(CGPoint, CGPoint)
    case shortcut(SkyDipShortcut)
    case named(SkyDipNamedGesture.Binding)

    public static func parse(_ text: String) throws -> Self? {
        let phrase = text.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !phrase.isEmpty else { return nil }
        func point(_ raw: String) throws -> CGPoint {
            let components = raw.components(separatedBy: ",")
            let xy = components.count == 1
                ? raw.components(separatedBy: " ")
                : components.map { $0.trimmingCharacters(in: .whitespaces) }
            guard xy.count == 2, xy.allSatisfy({ token in
                (1...6).contains(token.count) && token.allSatisfy { $0.isASCII && $0.isNumber }
            }), let x = Int(xy[0]), let y = Int(xy[1]), x <= 100_000, y <= 100_000
            else { throw SkyDipBlock.invalid }
            return CGPoint(x: x, y: y)
        }
        for prefix in ["double click at ", "double-click at ", "right click at ", "right-click at ", "hover at "] {
            guard phrase.hasPrefix(prefix) else { continue }
            let position = try point(String(phrase.dropFirst(prefix.count)))
            if prefix.hasPrefix("double") { return .doubleClick(position) }
            if prefix.hasPrefix("right") { return .rightClick(position) }
            return .hover(position)
        }
        if phrase.hasPrefix("drag from ") {
            let ends = String(phrase.dropFirst(10)).components(separatedBy: " to ")
            guard ends.count == 2 else { throw SkyDipBlock.invalid }
            let start = try point(ends[0]), end = try point(ends[1])
            guard start != end else { throw SkyDipBlock.invalid }
            return .drag(start, end)
        }
        if phrase.hasPrefix("shortcut ") || ["press command ", "press cmd ", "press cmd+", "press command+"]
            .contains(where: phrase.hasPrefix) {
            let chord = String(phrase.dropFirst(phrase.hasPrefix("shortcut ") ? 9 : 6))
            guard let shortcut = SkyDipShortcut(chord) else { throw SkyDipBlock.unauthorized }
            return .shortcut(shortcut)
        }
        return nil
    }

    public var detail: String {
        func xy(_ p: CGPoint) -> String { String(format: "%.0f, %.0f", p.x, p.y) }
        switch self {
        case .hover(let p): return "Hover at \(xy(p))"
        case .rightClick(let p): return "Right-click at \(xy(p))"
        case .doubleClick(let p): return "Double-click at \(xy(p))"
        case .drag(let p, let q): return "Drag from \(xy(p)) to \(xy(q))"
        case .shortcut(let shortcut): return shortcut.detail
        case .named(let binding): return binding.detail
        }
    }

    func accepts(_ target: SkyDipTarget) -> Bool {
        guard target.pid > 0, SkyDipControls.allows(target.bundleID) else { return false }
        func valid(_ point: CGPoint) -> Bool {
            point.x.isFinite && point.y.isFinite && point.x >= 0 && point.y >= 0 &&
                point.x < target.bounds.width && point.y < target.bounds.height
        }
        switch self {
        case .hover(let p), .rightClick(let p), .doubleClick(let p): return valid(p)
        case .drag(let p, let q): return p != q && valid(p) && valid(q)
        case .shortcut(let shortcut): return shortcut.allows(target.bundleID)
        case .named(let binding):
            return binding.target == target && target.bounds.contains(binding.start.bounds)
                && (binding.end.map { target.bounds.contains($0.bounds) } ?? true)
        }
    }

    func perform(_ target: SkyDipTarget, _ permit: SkyDipPermit) -> SkyDipResult {
        guard permit.active, accepts(target), SkyDipDesktop.target(matching: target.pid) == target else { return .stale }
        func global(_ p: CGPoint) -> CGPoint {
            CGPoint(x: target.bounds.minX + p.x, y: target.bounds.minY + p.y)
        }
        switch self {
        case .named(let binding):
            guard let mouse = Pointer(binding.start.point, target, permit, candidate: binding.start),
                  mouse.matches(binding.start.point, mouse.initial) else { return .stale }
            switch binding.kind {
            case .hover:
                guard let move = mouse.event(.mouseMoved, mouse.start, count: 0),
                      permit.issue(at: mouse.start, kind: .hover, { move.postToPid(target.pid) }) else { return .stopped }
            case .right: return mouse.click(right: true, twice: false)
            case .double: return mouse.click(right: false, twice: true)
            case .drag:
                guard let end = binding.end else { return .stale }
                return mouse.drag(to: end.point, candidate: end)
            }
        case .shortcut(let chord):
            guard let field = AX.focused(target), SkyDipControls.metadata(field) != nil,
                  SkyDipDesktop.target(matching: target.pid) == target,
                  let focused = AX.focused(target), CFEqual(field, focused) else { return .stale }
            let flags: CGEventFlags = chord.shift ? [.maskCommand, .maskShift] : .maskCommand
            guard SkyDipDesktop.key(chord.code, flags, target, permit) else { return .stale }
        case .drag(let p, let q):
            guard let mouse = Pointer(global(p), target, permit) else { return .stale }
            return mouse.drag(to: global(q))
        case .hover(let p), .rightClick(let p), .doubleClick(let p):
            guard let mouse = Pointer(global(p), target, permit) else { return .stale }
            switch self {
            case .hover:
                guard let move = mouse.event(.mouseMoved, mouse.start, count: 0),
                      mouse.matches(mouse.start, mouse.initial) else { return .stale }
                guard permit.issue(at: mouse.start, kind: .hover, { move.postToPid(target.pid) }) else { return .stopped }
            case .rightClick: return mouse.click(right: true, twice: false)
            case .doubleClick: return mouse.click(right: false, twice: true)
            default: return .unavailable
            }
        }
        return .unconfirmed
    }
}

/// An application-scoped set of physical key equivalents. No arbitrary
/// keycodes, Return, paste, system shortcuts or persistent modifier state.
public struct SkyDipShortcut: Equatable, Sendable {
    fileprivate let code: Int
    fileprivate let shift: Bool
    private let key: String

    fileprivate init?(_ raw: String) {
        let words = raw.replacingOccurrences(of: " + ", with: " ").replacingOccurrences(of: "+", with: " ")
            .components(separatedBy: " ")
        guard (words.count == 2 || (words.count == 3 && words[1] == "shift")),
              ["command", "cmd"].contains(words[0]), let last = words.last else { return nil }
        let codes = [
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "f": kVK_ANSI_F, "g": kVK_ANSI_G,
            "i": kVK_ANSI_I, "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U,
            "w": kVK_ANSI_W, "z": kVK_ANSI_Z, "left": kVK_LeftArrow, "right": kVK_RightArrow,
            "up": kVK_UpArrow, "down": kVK_DownArrow, "1": kVK_ANSI_1, "2": kVK_ANSI_2,
            "3": kVK_ANSI_3, "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6,
            "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9
        ]
        guard let number = codes[last], words.count == 2 || ["g", "t", "z"].contains(last) else { return nil }
        key = last
        shift = words.count == 3
        code = number
    }

    fileprivate var detail: String {
        let description = "Press Command-" + (shift ? "Shift-" : "") + key.uppercased()
        switch key {
        case "s": return description + " (save the current document)"
        case "w": return description + " (close the current document)"
        default: return description
        }
    }

    fileprivate func allows(_ id: String) -> Bool {
        let editor = ["com.apple.TextEdit", "com.apple.iWork.Numbers", "com.apple.iWork.Pages",
                      "com.apple.iWork.Keynote", "com.microsoft.Excel", "com.microsoft.Word"].contains(id)
        let browser = SkyDipCommand.browsers.contains(id)
        switch key {
        case "a", "f", "g", "left", "right", "up", "down": return editor || browser
        case "b", "i", "u", "s", "w", "z": return editor
        case "t", "1", "2", "3", "4", "5", "6", "7", "8", "9": return browser
        default: return false
        }
    }
}

private struct Pointer {
    let start: CGPoint
    let target: SkyDipTarget
    let permit: SkyDipPermit
    let number: Int
    let initial: AXUIElement

    private static func screen(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x, y: CGDisplayBounds(CGMainDisplayID()).height - p.y)
    }

    init?(_ start: CGPoint, _ target: SkyDipTarget, _ permit: SkyDipPermit, candidate: SkyDipCandidate? = nil) {
        guard let node = SkyDipControls.locate(start, target, candidate: candidate) else { return nil }
        let number = NSWindow.windowNumber(at: Self.screen(start), belowWindowWithWindowNumber: 0)
        guard number > 0 else { return nil }
        self.start = start
        self.target = target
        self.permit = permit
        self.initial = node
        self.number = number
    }

    func matches(_ point: CGPoint, _ expected: AXUIElement? = nil) -> Bool {
        guard permit.active, NSWindow.windowNumber(at: Self.screen(point), belowWindowWithWindowNumber: 0) == number,
              let current = SkyDipControls.locate(point, target) else { return false }
        return expected.map { CFEqual(current, $0) } ?? true
    }

    /// As in tap(), retain AppKit's window-relative location when converting
    /// for delivery to the captured PID. Never move the global mouse cursor.
    func event(_ type: NSEvent.EventType, _ point: CGPoint, count: Int = 1) -> CGEvent? {
        let location = CGPoint(x: point.x - target.bounds.minX, y: Self.screen(point).y + target.bounds.minY)
        let pressed = type == .leftMouseDown || type == .rightMouseDown || type == .leftMouseDragged
        guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number, context: nil,
            eventNumber: count, clickCount: count, pressure: pressed ? 1 : 0)?.cgEvent else { return nil }
        event.flags = []
        // AppKit's synthetic right-click events can retain the left button
        // number when converted to CGEvent. Set it for both halves of the pair.
        if type == .rightMouseDown || type == .rightMouseUp {
            event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(CGMouseButton.right.rawValue))
        }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(number))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(number))
        event.setIntegerValueField(.eventSourceUserData, value: MiniSkydiveConstants.syntheticEventTag)
        return event
    }

    func click(right: Bool, twice: Bool) -> SkyDipResult {
        for count in 1...(twice ? 2 : 1) {
            guard let down = event(right ? .rightMouseDown : .leftMouseDown, start, count: count),
                  let up = event(right ? .rightMouseUp : .leftMouseUp, start, count: count),
                  matches(start, initial) else { return count == 1 ? .stale : .unconfirmed }
            guard permit.issue(at: start, kind: right ? .rightClick : (twice ? .doubleClick : .press), {
                down.postToPid(target.pid)
                up.postToPid(target.pid)
            }) else { return .stopped }
        }
        return .unconfirmed
    }

    func drag(to end: CGPoint, candidate: SkyDipCandidate? = nil) -> SkyDipResult {
        guard let destination = SkyDipControls.locate(end, target, candidate: candidate), matches(end, destination),
              let down = event(.leftMouseDown, start), var release = event(.leftMouseUp, start),
              matches(start, initial) else { return .stale }
        guard permit.issue(at: start, kind: .drag, { down.postToPid(target.pid) }) else { return .stopped }
        // Always release at the last point actually posted, even after
        // cancellation, an occluded window, a moving target, or event failure.
        defer { release.postToPid(target.pid) }
        let length = hypot(end.x - start.x, end.y - start.y)
        let steps = Int(min(24, max(3, ceil(length / 25))))
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let p = CGPoint(x: start.x + t * (end.x - start.x), y: start.y + t * (end.y - start.y))
            Thread.sleep(forTimeInterval: 0.006)
            guard matches(p, i == steps ? destination : nil),
                  let move = event(.leftMouseDragged, p), let up = event(.leftMouseUp, p) else { return .unconfirmed }
            guard permit.issue(at: p, kind: .drag, { move.postToPid(target.pid) }) else { return .stopped }
            release = up
        }
        return .unconfirmed
    }
}
