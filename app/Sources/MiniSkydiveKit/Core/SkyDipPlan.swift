import Foundation
import CoreGraphics
import CryptoKit

/// Model output is a bounded proposal. Only the native controller can authorize it.
public struct SkyDipChoice: Codable, Equatable, Sendable {
    public enum Action: String, Codable, Sendable {
        case choose, answer, draft, clarify, down, up, next, previous, fill, wait, point, window
    }
    public let action: Action
    public let id: Int?
    public let x: Int?
    public let y: Int?
    public let text: String?

    // The wire schema is flat. JSONDecoder and JSONSerialization may pick
    // different occurrences of a repeated key, so also count the actual pairs.
    private static func fieldCount(_ bytes: Data) -> Int {
        var quoted = false, escaped = false
        var fields = 0
        for byte in bytes {
            if escaped { escaped = false; continue }
            if quoted && byte == 92 { escaped = true; continue } // backslash
            if byte == 34 { quoted.toggle() } // quote
            if !quoted && byte == 58 { fields += 1 }
        }
        return fields
    }

    public static func decode(_ raw: String) throws -> Self {
        let data = Data(raw.utf8)
        guard data.count <= 8192,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              fieldCount(data) == obj.count,
              let choice = try? JSONDecoder().decode(Self.self, from: data)
        else { throw SkyDipBlock.invalid }
        switch choice.action {
        case .choose, .window:
            guard Set(obj.keys) == ["action", "id"], let id = choice.id, (1...80).contains(id) else {
                throw SkyDipBlock.invalid
            }
        case .point:
            guard Set(obj.keys) == ["action", "x", "y", "text"], let x = choice.x, let y = choice.y,
                  (0..<1000).contains(x), (0..<1000).contains(y), let text = choice.text,
                  SkyDipInput.safeLabel(text) else { throw SkyDipBlock.invalid }
        case .fill:
            guard Set(obj.keys) == ["action", "id", "text"], let id = choice.id, (1...80).contains(id),
                  let text = choice.text, SkyDipCommand.validDraft(text), text.count <= 512
            else { throw SkyDipBlock.invalid }
        case .answer, .draft, .clarify, .wait:
            guard Set(obj.keys) == ["action", "text"], let value = choice.text,
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, value.count <= 3000
            else { throw SkyDipBlock.invalid }
        default:
            guard obj.count == 1 else { throw SkyDipBlock.invalid }
        }
        return choice
    }
}

public enum SkyDipBlock: LocalizedError, Equatable {
    case invalid, changed, ambiguous, unauthorized, stalled, limit
    public var errorDescription: String? {
        switch self {
        case .invalid: return "I couldn't verify the response. No further input."
        case .changed: return "The target changed. Please try again."
        case .ambiguous: return "I need a unique visible label. Which item do you mean?"
        case .unauthorized: return "That action needs a more specific request."
        case .stalled: return "Progress stopped. Check the last change."
        case .limit: return "Reached the task limit. Check progress before continuing."
        }
    }
}

/// Retain enough to show a host and compare the exact destination (including
/// query and fragment). Never retain a raw href in a scene, prompt or history.
struct SkyDipDestination: Equatable, Sendable {
    let host: String
    private let fingerprint: SHA256.Digest

    init?(_ url: URL) {
        guard SkyDipControls.safeLink(url), let host = url.host else { return nil }
        self.host = host.lowercased()
        fingerprint = SHA256.hash(data: Data(url.absoluteString.utf8))
    }
}

public struct SkyDipCandidate: Equatable, Sendable {
    public let label: String
    public let role: String
    public let bounds: CGRect
    let destination: SkyDipDestination?
    public var linkHost: String? { destination?.host }

    public init(label: String, role: String, bounds: CGRect, url: URL? = nil) {
        self.label = label
        self.role = role
        self.bounds = bounds
        self.destination = role == "AXLink" ? url.flatMap(SkyDipDestination.init) : nil
    }
    public var point: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
    public var key: String { Self.normalized(label) }
    public static func normalized(_ label: String) -> String {
        label.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                      locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// App-owned evidence lives only for the active interaction. Times use system uptime.
/// Adapted from MiniSkydive-Pro's AV sync buffer. Never replace an expired anchor with the latest.
public struct SkyDipView: Equatable, Sendable {
    public let target: SkyDipTarget
    public let candidates: [SkyDipCandidate]
    public let visibleText: [String]
    public let pointer: CGPoint
    public let time: TimeInterval
    public let complete: Bool
    public init(target: SkyDipTarget, candidates: [SkyDipCandidate], pointer: CGPoint,
                time: TimeInterval = ProcessInfo.processInfo.systemUptime, visibleText: [String] = [],
                complete: Bool = true) {
        self.complete = complete && candidates.count <= 80
        self.visibleText = Array(visibleText.prefix(96))
        self.target = target
        self.candidates = Array(candidates.prefix(80))
        self.pointer = pointer
        self.time = time
    }

    public func unique(_ item: SkyDipCandidate) throws -> SkyDipCandidate {
        let matches = candidates.filter { $0.key == item.key && $0.role == item.role }
        guard !item.key.isEmpty, matches.count == 1, let found = matches.first,
              target.bounds.contains(found.point) else { throw SkyDipBlock.ambiguous }
        if item.role == "AXLink", item.destination == nil || item.destination != found.destination {
            throw SkyDipBlock.changed
        }
        return found
    }

    public func pointed(above: Bool = false) throws -> SkyDipCandidate {
        let hits = candidates.filter { $0.bounds.contains(pointer) }
        guard hits.count == 1, let hit = hits.first else { throw SkyDipBlock.ambiguous }
        if !above { return try unique(hit) }
        let rows = candidates.filter {
            $0.role == hit.role && $0.bounds.minX <= pointer.x && $0.bounds.maxX >= pointer.x &&
                $0.bounds.maxY <= hit.bounds.minY
        }.sorted { $0.bounds.maxY > $1.bounds.maxY }
        guard let first = rows.first, rows.dropFirst().first?.bounds.maxY != first.bounds.maxY
        else { throw SkyDipBlock.ambiguous }
        return try unique(first)
    }
}

public struct SkyDipTimeline {
    private var samples: [SkyDipView] = []
    public init() {}
    public mutating func add(_ sample: SkyDipView) {
        if let last = samples.last, last.time > sample.time { return }
        samples.removeAll { sample.time - $0.time > 4 || $0.target != sample.target }
        if samples.count >= 40 { samples.removeFirst() }
        samples.append(sample)
    }
    public func anchor(at time: TimeInterval) -> SkyDipView? {
        samples.last { $0.time <= time && time - $0.time <= 0.55 }
    }
}

public struct SkyDipJob {
    public private(set) var instructions: [String]
    public private(set) var verified: [String] = []
    private var used = Set<String>()
    private var decisions = 0
    public init(_ goal: String) { instructions = [goal] }
    public mutating func correct(_ correction: String) throws {
        guard instructions.count < 8 else { throw SkyDipBlock.limit }
        instructions.append(correction)
        used.removeAll()
    }
    public mutating func beginDecision() throws {
        guard decisions < 12 else { throw SkyDipBlock.limit }
        decisions += 1
    }
    public mutating func record(_ result: SkyDipResult, identity: String) throws {
        guard result.verified else { throw SkyDipBlock.stalled }
        verified.append(identity)
    }
    public mutating func reserve(_ identity: String) throws {
        guard verified.count < 24 else { throw SkyDipBlock.limit }
        guard used.insert(identity).inserted else { throw SkyDipBlock.stalled }
    }

    public static func recipe(_ text: String) -> [SkyDipCommand]? {
        let units = text.lowercased().components(separatedBy: " then ")
        guard (2...5).contains(units.count) else { return nil }
        var commands = [SkyDipCommand]()
        for item in units {
            guard let command = SkyDipCommand.parse(item.trimmingCharacters(in: CharacterSet(charactersIn: ", "))) else { return nil }
            switch command {
            case .nextTab, .previousTab, .newTab, .selectTab, .scroll: commands.append(command)
            default: return nil
            }
        }
        return commands
    }
}

/// A duplicate label never grants a model permission to guess. The user can
/// refer to a short-lived number only while the exact set of matches survives.
public struct SkyDipNumbers: Sendable {
    public let view: SkyDipView
    public let items: [SkyDipCandidate]
    public let marking: Bool
    public let id = UUID()

    public init(view: SkyDipView, matches: [SkyDipCandidate], marking: Bool) throws {
        guard (2...9).contains(matches.count), let first = matches.first, !first.key.isEmpty,
              view.candidates.filter({ $0.key == first.key }) == matches else { throw SkyDipBlock.ambiguous }
        for (index, item) in matches.enumerated() {
            guard view.target.bounds.contains(item.point), item.bounds.width >= 12, item.bounds.height >= 12,
                  !matches.dropFirst(index + 1).contains(where: { $0.bounds.intersects(item.bounds) })
            else { throw SkyDipBlock.ambiguous }
        }
        self.view = view
        self.items = matches
        self.marking = marking
    }

    public static func index(_ raw: String) -> Int? {
        let parts = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!"))
            .split(whereSeparator: \.isWhitespace)
        let allowed = ["", "number", "choose", "choose number", "select", "select number"]
        guard let last = parts.last, allowed.contains(parts.dropLast().joined(separator: " ")) else { return nil }
        let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
        if let n = words.firstIndex(of: String(last)) { return n }
        guard last.count == 1, let n = Int(last), (1...9).contains(n) else { return nil }
        return n - 1
    }

    public func resolve(index: Int, fresh: SkyDipView) throws -> SkyDipCandidate {
        guard items.indices.contains(index), fresh.time >= view.time, fresh.time - view.time <= 15,
              fresh.target == view.target, fresh.candidates.filter({ $0.key == items[index].key }) == items
        else { throw SkyDipBlock.changed }
        return items[index]
    }
}

extension SkyDipView {
    public enum Reference { case here, above, below, left, right }

    public static func reference(_ phrase: String) -> Reference? {
        switch phrase {
        case "that", "this", "that one", "this one": return .here
        case "above it", "the one above it", "the one above", "above that", "the row above it": return .above
        case "below it", "the one below it", "the one below", "below that", "the row below it": return .below
        case "left of it", "the one to the left", "the one left of it": return .left
        case "right of it", "the one to the right", "the one right of it": return .right
        default: return nil
        }
    }

    /// Resolve relative to one time-aligned control, never whichever item
    /// happens to be under the pointer when recognition finishes.
    public func pointed(_ direction: Reference) throws -> SkyDipCandidate {
        if direction == .here || direction == .above { return try pointed(above: direction == .above) }
        let origin = try pointed()
        func distance(_ item: SkyDipCandidate) -> CGFloat? {
            guard item.role == origin.role, item != origin else { return nil }
            let rect = item.bounds
            switch direction {
            case .below where rect.minX <= pointer.x && rect.maxX >= pointer.x:
                return rect.minY - origin.bounds.maxY
            case .left where rect.minY <= pointer.y && rect.maxY >= pointer.y:
                return origin.bounds.minX - rect.maxX
            case .right where rect.minY <= pointer.y && rect.maxY >= pointer.y:
                return rect.minX - origin.bounds.maxX
            default: return nil
            }
        }
        let rows = candidates.compactMap { item -> (SkyDipCandidate, CGFloat)? in
            guard let d = distance(item), d >= 0 else { return nil }
            return (item, d)
        }.sorted { $0.1 < $1.1 }
        guard let first = rows.first, rows.dropFirst().first?.1 != first.1 else { throw SkyDipBlock.ambiguous }
        return try unique(first.0)
    }
}
