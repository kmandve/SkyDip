import Foundation
import CoreGraphics

/// A committed sequence is parsed as a whole before issuing its first action.
/// Screen text and model responses never pass through this grammar.
public enum SkyDipStep: Equatable, Sendable {
    case press(String)
    case email(sender: String?, subject: String?)
    case link(String)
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
        var taskGoal: String?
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
            taskGoal = goal
            text = goal.trimmingCharacters(in: .whitespaces)
            if text.lowercased().hasPrefix("please ") { text.removeFirst(7) }
        }
        let lower = text.lowercased()
        let pieces = text.replacingOccurrences(of: " then ", with: "\n", options: .caseInsensitive)
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,")) }
        // The Task button must also keep explicit mail/link steps deterministic.
        if let taskGoal, !pieces.contains(where: isMailOrLink) { return [.goal(taskGoal)] }
        if ["type ", "dictate ", "write the words "].contains(where: lower.hasPrefix) { return nil }
        guard (1...12).contains(pieces.count) else { throw SkyDipBlock.limit }
        if pieces.count == 1 {
            guard isMailOrLink(text) || ["fill ", "enter ", "press ", "click here", "click there", "click at ", "wait for "]
                .contains(where: lower.hasPrefix) else { return nil }
        }
        var result = [Self]()
        for (i, piece) in pieces.enumerated() {
            let part = piece.trimmingCharacters(in: CharacterSet(charactersIn: ".! "))
            let phrase = part.lowercased()
            guard !part.isEmpty else { throw SkyDipBlock.invalid }
            if case .blocked = SkyDipCommand.parse(part) { throw SkyDipBlock.unauthorized }
            if isMailOrLink(part) {
                result.append(try mailOrLink(part))
            } else if phrase == "click here" || phrase == "click there" {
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

    private static func isMailOrLink(_ text: String) -> Bool {
        let prefix = text.lowercased().split(whereSeparator: \.isWhitespace).prefix(2).joined(separator: " ")
        return ["open email", "click link", "open link"].contains(prefix.trimmingCharacters(in: .punctuationCharacters))
    }

    private static func mailOrLink(_ text: String) throws -> Self {
        let words = text.split(whereSeparator: \.isWhitespace)
        func label(_ parts: ArraySlice<Substring>) throws -> String {
            let value = parts.joined(separator: " ")
            guard SkyDipInput.safeLabel(value) else { throw SkyDipBlock.unauthorized }
            return value
        }
        guard words.count >= 3 else { throw SkyDipBlock.invalid }
        if words[1].lowercased() == "link" { return .link(try label(words[2...])) }
        guard words[1].lowercased() == "email" else { throw SkyDipBlock.invalid }
        switch words[2].lowercased() {
        case "about": return .email(sender: nil, subject: try label(words[3...]))
        case "from":
            if let split = words[3...].firstIndex(where: { $0.lowercased() == "about" }) {
                return .email(sender: try label(words[3..<split]), subject: try label(words[(split + 1)...]))
            }
            return .email(sender: try label(words[3...]), subject: nil)
        default: throw SkyDipBlock.invalid
        }
    }

    /// Match both fields of one accessible record, never text in a neighboring
    /// row, the message body or a substring of another sender's name.
    public func visibleMatch(in view: SkyDipView) throws -> SkyDipCandidate? {
        guard view.complete else { throw SkyDipBlock.ambiguous }
        let matches: [SkyDipCandidate]
        switch self {
        case .email(let sender, let subject):
            guard sender != nil || subject != nil else { throw SkyDipBlock.invalid }
            let from = sender.map(SkyDipCandidate.normalized), about = subject.map(SkyDipCandidate.normalized)
            matches = view.candidates.filter { item in
                guard ["AXRow", "AXButton", "AXLink"].contains(item.role),
                      let record = item.mailRecord else { return false }
                return (from == nil || from == record.sender) && (about == nil || about == record.subject)
            }
        case .link(let label):
            let key = SkyDipCandidate.normalized(label)
            matches = view.candidates.filter { $0.role == "AXLink" && $0.key == key }
        default: throw SkyDipBlock.invalid
        }
        guard let item = matches.first else { return nil }
        guard matches.count == 1 else { throw SkyDipBlock.ambiguous }
        guard !item.bounds.isEmpty, view.target.bounds.contains(item.bounds), SkyDipInput.safeLabel(item.label),
              item.role != "AXLink" || item.linkHost != nil else { throw SkyDipBlock.unauthorized }
        return item
    }
}

extension SkyDipCandidate {
    var mailRecord: (sender: String, subject: String)? {
        let parts = key.split(omittingEmptySubsequences: false) { "·•—|".contains($0) }
        guard parts.count == 2 else { return nil }
        var sender = parts[0].trimmingCharacters(in: .whitespaces)
        var subject = parts[1].trimmingCharacters(in: .whitespaces)
        if sender.hasPrefix("from ") { sender.removeFirst(5) }
        else if sender.hasPrefix("from: ") { sender.removeFirst(6) }
        if subject.hasPrefix("subject: ") { subject.removeFirst(9) }
        guard !sender.isEmpty, !subject.isEmpty else { return nil }
        return (sender, subject)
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
    private var completedControls = [SkyDipCandidate]()
    public var hasCompletedControl: Bool { !completedControls.isEmpty }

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

    public mutating func verify(_ result: SkyDipResult, advance: Bool = true,
                                control: SkyDipCandidate? = nil) throws {
        guard current != nil, result.verified, uncertain else { throw SkyDipBlock.stalled }
        history.append(String(result.message.prefix(180)))
        if let control { completedControls.append(control) }
        uncertain = false
        if advance { index += 1 }
    }

    /// Preserve the original observation IDs. When the user names a particular
    /// field or button, other controls of that kind aren't substitutes, even
    /// if the named control disappears after a verified action.
    public func proposals(for goal: String, candidates: [SkyDipCandidate]) -> [Int: SkyDipChoice.Action] {
        func words(_ text: String) -> String {
            let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                      locale: Locale(identifier: "en_US_POSIX"))
            return folded.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        }
        func action(_ item: SkyDipCandidate) -> SkyDipChoice.Action? {
            switch item.role {
            case "AXTextField", "AXTextArea", "AXComboBox": return .fill
            case "AXButton", "AXLink", "AXDisclosureTriangle", "AXPopUpButton",
                 "AXRow", "AXCheckBox", "AXRadioButton", "AXTab": return .choose
            default: return nil
            }
        }
        let requests = (adjustments.reversed() + [goal]).map { " " + words($0) + " " }
        let known = candidates + completedControls
        var allowed = [SkyDipChoice.Action: Set<String>]()
        for kind in [SkyDipChoice.Action.fill, .choose] {
            let names = Set(known.filter { action($0) == kind }.map { words($0.label) }.filter { !$0.isEmpty })
            for request in requests {
                let matches = names.filter { request.contains(" " + $0 + " ") }
                if !matches.isEmpty { allowed[kind] = matches; break }
            }
        }
        var result = [Int: SkyDipChoice.Action]()
        for (index, item) in candidates.enumerated() {
            guard let kind = action(item), SkyDipInput.safeLabel(item.label),
                  item.role != "AXLink" || item.linkHost != nil,
                  !completedControls.contains(item),
                  allowed[kind]?.contains(words(item.label)) != false else { continue }
            result[index + 1] = kind
        }
        return result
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
