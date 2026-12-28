import Foundation
import CoreGraphics

/// A committed sequence is parsed as a whole before issuing its first action.
/// Screen text and model responses never pass through this grammar.
public enum SkyDipStep: Equatable, Sendable {
    case press(String)
    case fill(String, String)
    case see(String)
    case atPointer
    case at(Int, Int)
    case key(SkyDipCommand)
    case consult(String)
    case goal(String)

    public static func steps(_ raw: String) throws -> [Self]? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("please ") { text.removeFirst(7) }
        guard !text.isEmpty, text.utf8.count <= 4096, !text.contains("?"),
              !text.contains("\n"), !text.contains(";") else { return nil }
        if case .blocked = SkyDipCommand.parse(text) { return nil }
        if text.lowercased().hasPrefix("task ") || text.lowercased().hasPrefix("task: ") {
            let goal = String(text.dropFirst(text.lowercased().hasPrefix("task: ") ? 6 : 5))
            guard !goal.trimmingCharacters(in: .whitespaces).isEmpty else { throw SkyDipBlock.invalid }
            // The Task button must not turn a shortcut into an inference.
            if let command = SkyDipCommand.parse(goal) {
                switch command {
                case .nextTab, .previousTab, .newTab, .scroll: return [.key(command)]
                case .blocked: throw SkyDipBlock.unauthorized
                default: break
                }
            }
            if let recipe = SkyDipJob.recipe(goal) { return recipe.map { .key($0) } }
            return [.goal(goal)]
        }
        let lower = text.lowercased()
        if ["type ", "dictate ", "write the words "].contains(where: lower.hasPrefix) { return nil }
        let pieces = text.replacingOccurrences(of: " then ", with: "\n", options: .caseInsensitive)
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,")) }
        guard (1...12).contains(pieces.count) else { throw SkyDipBlock.limit }
        if pieces.count == 1 {
            guard ["fill ", "enter ", "press ", "click here", "click there", "click at ", "wait for "]
                .contains(where: lower.hasPrefix) else { return nil }
        }
        var result = [Self]()
        for (i, piece) in pieces.enumerated() {
            let part = piece.trimmingCharacters(in: CharacterSet(charactersIn: ".! "))
            let phrase = part.lowercased()
            guard !part.isEmpty else { throw SkyDipBlock.invalid }
            if case .blocked = SkyDipCommand.parse(part) { throw SkyDipBlock.unauthorized }
            if phrase == "click here" || phrase == "click there" {
                guard pieces.count == 1 else { throw SkyDipBlock.unauthorized }
                result.append(.atPointer)
            } else if phrase.hasPrefix("click at ") {
                let xy = phrase.dropFirst(9).split { $0 == "," || $0.isWhitespace }
                guard xy.count == 2, let x = Int(xy[0]), let y = Int(xy[1]),
                      x >= 0, y >= 0, x <= 100_000, y <= 100_000 else { throw SkyDipBlock.invalid }
                result.append(.at(x,y))
            } else if phrase.hasPrefix("fill ") || phrase.hasPrefix("enter ") {
                let enter = phrase.hasPrefix("enter ")
                let rest = String(piece.dropFirst(enter ? 6 : 5))
                guard let split = rest.range(of: enter ? " into " : " with ", options: .caseInsensitive)
                else { throw SkyDipBlock.invalid }
                let left = String(rest[..<split.lowerBound]), right = String(rest[split.upperBound...])
                let label = (enter ? right : left).trimmingCharacters(in: CharacterSet(charactersIn: " .!"))
                let value = (enter ? left : right).trimmingCharacters(in: .whitespaces)
                guard SkyDipInput.safeLabel(label), SkyDipCommand.validDraft(value), value.count <= 512
                else { throw SkyDipBlock.unauthorized }
                result.append(.fill(label, value))
            } else if ["click ", "press ", "select ", "choose "].contains(where: phrase.hasPrefix) {
                let label = String(part.drop { !$0.isWhitespace }).trimmingCharacters(in: .whitespaces)
                guard SkyDipInput.safeLabel(label) else { throw SkyDipBlock.unauthorized }
                result.append(.press(label))
            } else if phrase.hasPrefix("wait for ") {
                let label = String(part.dropFirst(9))
                guard !label.isEmpty, label.count <= 120 else { throw SkyDipBlock.invalid }
                result.append(.see(label))
            } else if i == pieces.count-1 && ["summarize ", "summarise ", "describe ", "compare ", "explain "]
                        .contains(where: phrase.hasPrefix) {
                result.append(.consult(part))
            } else if let cmd = SkyDipCommand.parse(part) {
                switch cmd {
                case .nextTab, .previousTab, .newTab, .scroll, .find: result.append(.key(cmd))
                default: throw SkyDipBlock.unauthorized
                }
            } else { throw SkyDipBlock.invalid }
        }
        return result
    }
}

public struct SkyDipProgress: Sendable {
    public let start: SkyDipTarget
    public let steps: [SkyDipStep]
    public private(set) var index = 0
    public private(set) var history = [String]()
    public private(set) var uncertain = false
    public private(set) var decisions = 0
    public private(set) var adjustments = [String]()
    private var used = Set<String>()
    public init(start: SkyDipTarget, steps: [SkyDipStep]) {
        self.start = start
        self.steps = steps
    }
    public var current: SkyDipStep? { steps.indices.contains(index) ? steps[index] : nil }

    public mutating func decision() throws {
        guard !uncertain, decisions < 16 else { throw SkyDipBlock.limit }
        decisions += 1
    }

    public mutating func revise(_ detail: String) throws {
        guard !uncertain, adjustments.count < 5, detail.utf8.count <= 1024 else { throw SkyDipBlock.limit }
        adjustments.append(detail)
    }

    /// Set before any native call. A cancelled or unacknowledged effect never
    /// becomes a candidate for automatic replay, even if the user says "resume".
    public mutating func begin(_ identity: String) throws {
        guard current != nil, !uncertain, history.count < 24 else { throw SkyDipBlock.limit }
        guard used.insert("\(index) \(identity)").inserted else { throw SkyDipBlock.stalled }
        uncertain = true
    }

    public mutating func verify(_ result: SkyDipResult, advance: Bool = true) throws {
        guard current != nil, result.verified, uncertain else { throw SkyDipBlock.stalled }
        history.append(String(result.message.prefix(180)))
        uncertain = false
        if advance { index += 1 }
    }

    public mutating func observed(_ message: String) throws {
        guard !uncertain, current != nil else { throw SkyDipBlock.stalled }
        history.append(String(message.prefix(180)))
        index += 1
    }
}

/// Bounded local conversation. No image or control privileges transfer to a follow-up.
public struct SkyDipConversation {
    private var turns: [(time: TimeInterval, user: String, response: String)] = []
    public init() {}
    public mutating func add(_ question: String, _ answer: String, now: TimeInterval) {
        guard !answer.isEmpty else { return }
        turns.removeAll { now - $0.time > 180 || $0.time > now }
        turns.append((now, String(question.prefix(320)), String(answer.prefix(700))))
        if turns.count > 4 { turns.removeFirst() }
    }
    public func context(now: TimeInterval) -> [[String: String]] {
        turns.filter { now >= $0.time && now - $0.time <= 180 }.suffix(3).map {
            ["request": $0.user, "answer": $0.response]
        }
    }
}
