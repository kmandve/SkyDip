import Foundation
import CoreGraphics

/// A committed sequence is parsed as a whole before issuing its first action.
/// Screen text and model responses never pass through this grammar.
public enum SkyDipStep: Equatable, Sendable {
    case press(String)
    case email(sender: String?, subject: String?)
    case link(String)
    case fill(String, String)
    case replace(String, String)
    case copyField(source: String, destination: String, app: String?)
    case switchTo(String)
    case profile(SkyDipProfile)
    case see(String)
    case waitUntil(String, seconds: Int)

    case atPointer
    case at(Int, Int)
    case namedGesture(SkyDipNamedGesture)
    case key(SkyDipCommand)
    case consult(String)
    case goal(String)
    case insertResult

    public static let maxSteps = 48
    package var resultDestination: Bool {
        switch self {
        case .switchTo, .key(.windows(.title)), .key(.windows(.appTitle)),
             .key(.windows(.side)), .key(.windows(.other)): return true
        default: return false
        }
    }
    public var expectation: (text: String, seconds: Int)? {
        switch self {
        case .see(let label): return (label, 15)
        case .waitUntil(let label, let seconds): return (label, seconds)
        default: return nil
        }
    }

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
                case .nextTab, .previousTab, .newTab, .selectTab, .closeTab, .closeWindow, .quitApp, .scroll,
                     .web, .browserBack, .browserForward, .windows: return [.key(command)]
                case .openApp(let bundle): return [.switchTo(bundle)]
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
        let pieces = text.replacingOccurrences(of: " and then ", with: " then ", options: .caseInsensitive)
            .replacingOccurrences(of: " then ", with: "\n", options: .caseInsensitive)
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,")) }
        guard (1...maxSteps).contains(pieces.count) else { throw SkyDipBlock.limit }
        // Use a model only for a goal. Explicit transfers, cross-app stages,
        // gestures and mail commands never grant a model these privileges.
        func extended(_ part: String) -> Bool {
            let phrase = part.lowercased()
            return isMailOrLink(part) || SkyDipProfile.parse(part) != nil || ["copy field ", "replace ", "hover ", "drag ", "double click ",
                "right click ", "double-click ", "right-click ", "shortcut ", "press command ", "press cmd+",
                "switch to ", "wait up to "].contains(where: phrase.hasPrefix)
        }
        if let taskGoal, !pieces.contains(where: extended) {
            // An exact deterministic chain can skip all inference. Preserve
            // open-ended goals if even one part is outside the narrow grammar.
            if let parsed = try stepsWithoutGoal(text), !parsed.isEmpty { return parsed }
            return [.goal(taskGoal)]
        }
        if ["type ", "dictate ", "write the words "].contains(where: lower.hasPrefix) { return nil }
        if pieces.count == 1 {
            guard extended(text) || ["fill ", "enter ", "press ", "click here", "click there", "click at ", "wait for ", "wait until "]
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
            } else if let profile = SkyDipProfile.parse(part) {
                result.append(.profile(profile))
            } else if case .openApp(let app) = SkyDipCommand.parse(part) {
                result.append(.switchTo(app))
            } else if phrase == "close it", case .switchTo(let bundle) = result.last {
                result.append(.key(.closeWindow(bundle)))
            } else if phrase.hasPrefix("task "), i == pieces.count - 1, i > 0 {
                let goal = String(part.dropFirst(5))
                guard !goal.isEmpty else { throw SkyDipBlock.invalid }
                result.append(.goal(goal))
            } else if phrase.hasPrefix("copy field ") {
                let rest = String(part.dropFirst(11))
                guard let split = rest.range(of: " to ", options: .caseInsensitive) else { throw SkyDipBlock.invalid }
                let from = String(rest[..<split.lowerBound]).trimmingCharacters(in: .whitespaces)
                var to = String(rest[split.upperBound...]).trimmingCharacters(in: .whitespaces)
                var app: String?
                if let suffix = to.range(of: " in ", options: [.caseInsensitive, .backwards]) {
                    let name = String(to[suffix.upperBound...]).lowercased()
                    guard let bundle = SkyDipApplications.resolve(name) else { throw SkyDipBlock.unauthorized }
                    app = bundle
                    to = String(to[..<suffix.lowerBound])
                }
                guard SkyDipInput.safeLabel(from), SkyDipInput.safeLabel(to) else { throw SkyDipBlock.unauthorized }
                result.append(.copyField(source: from, destination: to, app: app))
            } else if let request = try SkyDipNamedGesture.parse(part) {
                result.append(.namedGesture(request))
            } else if let gesture = try SkyDipGesture.parse(part) {
                result.append(.key(.gesture(gesture)))
            } else if phrase == "click here" || phrase == "click there" {
                guard pieces.count == 1 else { throw SkyDipBlock.unauthorized }
                result.append(.atPointer)
            } else if phrase.hasPrefix("click at ") {
                let xy = phrase.dropFirst(9).split { $0 == "," || $0.isWhitespace }
                guard xy.count == 2, let x = Int(xy[0]), let y = Int(xy[1]),
                      x >= 0, y >= 0, x <= 100_000, y <= 100_000 else { throw SkyDipBlock.invalid }
                result.append(.at(x,y))
            } else if phrase.hasPrefix("fill ") || phrase.hasPrefix("enter ") || phrase.hasPrefix("replace ") {
                let enter = phrase.hasPrefix("enter ")
                let replace = phrase.hasPrefix("replace ")
                let rest = String(piece.dropFirst(enter ? 6 : (replace ? 8 : 5)))
                guard let split = rest.range(of: enter ? " into " : " with ", options: .caseInsensitive)
                else { throw SkyDipBlock.invalid }
                let left = String(rest[..<split.lowerBound]), right = String(rest[split.upperBound...])
                let label = (enter ? right : left).trimmingCharacters(in: CharacterSet(charactersIn: " .!"))
                let value = (enter ? left : right).trimmingCharacters(in: .whitespaces)
                guard SkyDipInput.safeLabel(label), SkyDipCommand.validDraft(value), value.count <= 512
                else { throw SkyDipBlock.unauthorized }
                result.append(replace ? .replace(label, value) : .fill(label, value))
            } else if ["click ", "press ", "select ", "choose "].contains(where: phrase.hasPrefix) {
                let label = String(part.drop { !$0.isWhitespace }).trimmingCharacters(in: .whitespaces)
                guard SkyDipInput.safeLabel(label) else { throw SkyDipBlock.unauthorized }
                result.append(.press(label))
            } else if phrase.hasPrefix("wait up to ") {
                let words = part.split(whereSeparator: \.isWhitespace)
                guard words.count >= 7, let seconds = Int(words[3]), (1...90).contains(seconds),
                      ["second", "seconds"].contains(words[4].lowercased()), words[5].lowercased() == "for"
                else { throw SkyDipBlock.invalid }
                let label = words.dropFirst(6).joined(separator: " ")
                guard !label.isEmpty, label.count <= 120 else { throw SkyDipBlock.invalid }
                result.append(.waitUntil(label, seconds: seconds))
            } else if phrase.hasPrefix("wait for ") || phrase.hasPrefix("wait until ") {
                let label = String(part.dropFirst(phrase.hasPrefix("wait until ") ? 11 : 9))
                guard !label.isEmpty, label.count <= 120 else { throw SkyDipBlock.invalid }
                result.append(.see(label))
            } else if i == pieces.count-1 && ["summarize ", "summarise ", "describe ", "compare ", "explain "]
                        .contains(where: phrase.hasPrefix) {
                result.append(.consult(part))
            } else if let cmd = SkyDipCommand.parse(part) {
                if case .windows(.title) = cmd, !phrase.contains("window") { throw SkyDipBlock.invalid }
                switch cmd {
                case .nextTab, .previousTab, .newTab, .selectTab, .scroll, .find, .closeTab, .closeWindow, .quitApp,
                     .web, .browserBack, .browserForward, .windows:
                    result.append(.key(cmd))
                default: throw SkyDipBlock.unauthorized
                }
            } else { throw SkyDipBlock.invalid }
        }
        return result
    }

    private static func stepsWithoutGoal(_ text: String) throws -> [Self]? {
        let plain = text.lowercased().replacingOccurrences(of: " and then ", with: " then ")
        guard !plain.hasPrefix("task"), !plain.contains(". "), !plain.contains(", "),
              !plain.contains(" and "), !plain.contains(" then task ") else { return nil }
        let parts = plain.components(separatedBy: " then ")
        // If a free-form clause needs interpretation, leave the whole goal
        // intact. Never convert a rejected explicit action into a model call.
        let explicit = ["fill ", "enter ", "press ", "click ", "select ", "choose ", "wait for ",
                        "wait until ", "next tab", "previous tab", "new tab", "scroll ", "find "]
        guard parts.allSatisfy({ part in explicit.contains(where: part.hasPrefix) }) else { return nil }
        return try steps(text)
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
    public static let maxDecisions = 48
    public static let maxEffects = 96
    public static let timeLimit: TimeInterval = 720
    public let deadline: TimeInterval
    public func allowsWork(at now: TimeInterval) -> Bool {
        now.isFinite && deadline.isFinite && now < deadline
    }
    public private(set) var start: SkyDipTarget
    public private(set) var steps: [SkyDipStep]
    public private(set) var index = 0
    public private(set) var history = [String]()
    public private(set) var stageResult: String?
    public private(set) var recentObservations = [[String]]()

    /// Short-lived evidence for references across scrolls and tab changes.
    /// The caller filters visible lines. Keep neither an image nor an AX tree.
    public mutating func rememberObservation(_ lines: [String]) {
        let bounded = lines.prefix(10).map { String($0.prefix(120)) }
        guard !bounded.isEmpty, bounded != recentObservations.last else { return }
        recentObservations.append(bounded)
        if recentObservations.count > 3 { recentObservations.removeFirst() }
    }
    /// Carry a bounded textual report to a user-named application. This is
    /// untrusted evidence. It is never parsed as a command or verified effect.
    public mutating func finishStage(_ report: String) throws {
        guard !uncertain, !report.isEmpty, steps.indices.contains(index + 1),
              steps[index + 1].resultDestination else { throw SkyDipBlock.invalid }
        switch current {
        case .goal, .consult: break
        default: throw SkyDipBlock.invalid
        }
        if steps.dropFirst(index + 2).first == .insertResult {
            guard index + 3 == steps.count, case .draft(let text) = SkyDipResultTransfer.draft(report) else {
                throw SkyDipBlock.invalid
            }
            stageResult = text
        } else {
            stageResult = String(report.prefix(800))
        }
        completedControls.removeAll()
        adjustments.removeAll()
        index += 1
    }
    public private(set) var uncertain = false
    public private(set) var decisions = 0
    public private(set) var adjustments = [String]()
    private var used = Set<String>()
    public private(set) var pendingProof: String?
    public private(set) var pendingControl: SkyDipCandidate?
    public private(set) var pendingModel = false
    public var resumable: Bool {
        current != nil && (!uncertain || pendingProof != nil) &&
            (decisions < Self.maxDecisions || pendingProof != nil) && history.count < Self.maxEffects
    }
    private var completedControls = [SkyDipCandidate]()

    public init(start: SkyDipTarget, steps: [SkyDipStep], started: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        self.start = start
        self.steps = steps
        // The same executor, proof, cancellation and approval checks apply
        // whether the speaker says each verb or gives a breadcrumb path.
        if steps.count == 1, case .goal(let request) = steps[0],
           let route = SkyDipNavigation.parse(request) {
            self.steps = route.labels.map(SkyDipStep.press) + [.consult(request)]
        }
        deadline = started + Self.timeLimit
    }
    public var current: SkyDipStep? { steps.indices.contains(index) ? steps[index] : nil }

    public mutating func decision() throws {
        guard !uncertain, decisions < Self.maxDecisions else { throw SkyDipBlock.limit }
        decisions += 1
    }

    public mutating func revise(_ detail: String) throws {
        guard !uncertain, adjustments.count < 5, detail.utf8.count <= 1024 else { throw SkyDipBlock.limit }
        guard let current, !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SkyDipBlock.invalid
        }
        switch current {
        case .goal, .consult:
            guard (adjustments + [detail]).reduce(0, { $0 + $1.utf8.count }) <= 2048 else { throw SkyDipBlock.limit }
        default:
            // A single correction replaces only the paused step. A complete
            // replacement sequence explicitly supersedes the unfinished tail.
            var replacement = detail.trimmingCharacters(in: .whitespaces)
            replacement = SkyDipIntent.replacement(in: replacement) ?? replacement
            if ["click ", "choose ", "select "].contains(where: replacement.lowercased().hasPrefix),
               !replacement.lowercased().hasPrefix("click link "), !replacement.lowercased().hasPrefix("click at "),
               !replacement.lowercased().contains(" then ") {
                replacement = "press " + replacement.drop(while: { !$0.isWhitespace }).dropFirst()
            }
            let replacementSteps: [SkyDipStep]?
            switch SkyDipCommand.parse(replacement) {
            case .nextTab?: replacementSteps = [.key(.nextTab)]
            case .previousTab?: replacementSteps = [.key(.previousTab)]
            case .newTab?: replacementSteps = [.key(.newTab)]
            case .selectTab(let choice)?: replacementSteps = [.key(.selectTab(choice))]
            case .scroll(let count)?: replacementSteps = [.key(.scroll(count))]
            default: replacementSteps = try SkyDipStep.steps(replacement)
            }
            guard let revised = replacementSteps, !revised.isEmpty,
                  index + revised.count <= SkyDipStep.maxSteps else { throw SkyDipBlock.invalid }
            if revised.count > 1 { steps.replaceSubrange(index..., with: revised) }
            else { steps[index] = revised[0] }
            // Explicit corrections are instructions, never model context.
            return
        }
        adjustments.append(detail)
    }

    /// Set before any native call. A cancelled or unacknowledged effect never
    /// becomes a candidate for automatic replay, even if the user says "resume".
    public mutating func begin(_ identity: String, proof: String? = nil,
                               model: Bool = false, control: SkyDipCandidate? = nil) throws {
        guard current != nil, !uncertain, history.count < Self.maxEffects else { throw SkyDipBlock.limit }
        guard used.insert("\(index) \(identity)").inserted else { throw SkyDipBlock.stalled }
        uncertain = true
        pendingProof = proof
        pendingModel = model
        pendingControl = control
    }

    /// A pre-dispatch refusal can never be confirmed by a later page change.
    public mutating func invalidateProof() {
        pendingProof = nil
        pendingControl = nil
        pendingModel = false
    }

    /// Rebind only after the native controller has verified an offered AX
    /// window. A changed title or a second window in the same app is stale.
    package mutating func arrived(_ target: SkyDipTarget, selected: SkyDipWindow) throws {
        guard uncertain, target.pid > 0, target.sameIdentity(as: selected.target),
              target.windowTitle == selected.target.windowTitle,
              SkyDipInput.allowsObservation(in: target.bundleID) else { throw SkyDipBlock.changed }
        switch current {
        case .key(.windows), .goal: break
        default: throw SkyDipBlock.unauthorized
        }
        start = target
        completedControls.removeAll()
        recentObservations.removeAll()
    }

    /// Only bind a new window at an explicitly requested app transition.
    public mutating func arrived(_ target: SkyDipTarget, bundle: String) throws {
        guard target.pid > 0, target.bundleID == bundle, uncertain else { throw SkyDipBlock.changed }
        switch current {
        case .switchTo(let requested) where requested == bundle: break
        case .profile where bundle == "com.google.Chrome" && start.pid == target.pid && bundle == start.bundleID: break
        case .copyField(_, _, let requested) where requested == bundle: break
        default: throw SkyDipBlock.unauthorized
        }
        start = target
        completedControls.removeAll()
        recentObservations.removeAll()
    }

    public mutating func verify(_ result: SkyDipResult, advance: Bool = true,
                                control: SkyDipCandidate? = nil) throws {
        guard current != nil, result.verified, uncertain else { throw SkyDipBlock.stalled }
        history.append(String(result.message.prefix(180)))
        if let control { completedControls.append(control) }
        uncertain = false
        pendingProof = nil
        pendingModel = false
        pendingControl = nil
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
        // After a named control disappears, a *different* noun from the
        // user's request may identify the next page's control (for example
        // "tracking" in "View tracking"). Never substitute a similar name,
        // a numeric variant, a field, a hidden instruction or an earlier ID.
        if let names = allowed[.choose], let request = requests.first, !completedControls.isEmpty,
           names.isDisjoint(with: candidates.map { words($0.label) }),
           ![" without ", " except ", " avoid ", " skip ", " never ", " not ", " only click "]
                .contains(where: request.contains) {
            let completed = Set(completedControls.flatMap { words($0.label).split(separator: " ").map(String.init) })
            let ignore: Set<String> = ["the", "and", "for", "from", "with", "that", "this", "after", "before",
                "then", "into", "about", "its", "out", "all", "among", "only", "just", "tell", "give", "name",
                "number", "return", "show", "open", "use", "press", "choose", "click", "select", "check", "look",
                "find", "view", "get", "see", "page", "link", "button", "answer", "read", "report", "details"]
            let remaining = Set(request.split(separator: " ").map(String.init)).subtracting(completed).subtracting(ignore)
            let options = candidates.compactMap { item -> String? in
                guard action(item) == .choose else { return nil }
                let name = words(item.label)
                let terms = name.split(separator: " ").map(String.init)
                guard terms.count <= 4, !terms.contains(where: { $0.contains(where: \.isNumber) }),
                      completed.isDisjoint(with: terms),
                      terms.contains(where: { $0.count >= 3 && remaining.contains($0) }) else { return nil }
                return name
            }
            if options.count == 1 { allowed[.choose]?.insert(options[0]) }
        }
        // A user can request pagination. A matching control is eligible
        // again only if a later page supplies distinct evidence at dispatch.
        let repeating = requests.contains { $0.contains(" until ") || $0.contains(" each page ") }
        var result = [Int: SkyDipChoice.Action]()
        for (index, item) in candidates.enumerated() {
            guard let kind = action(item), SkyDipInput.safeLabel(item.label),
                  item.role != "AXLink" || item.linkHost != nil,
                  !completedControls.contains(item) ||
                    (repeating && item.role == "AXButton" && ["next", "next page", "load more", "show more"].contains(item.key)),
                  allowed[kind]?.contains(words(item.label)) != false else { continue }
            result[index + 1] = kind
        }
        return result
    }

    public mutating func observed(_ message: String) throws {
        guard !uncertain, current != nil, history.count < Self.maxEffects else { throw SkyDipBlock.stalled }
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
        if turns.count > 8 { turns.removeFirst() }
    }
    public func context(now: TimeInterval) -> [[String: String]] {
        turns.filter { now >= $0.time && now - $0.time <= 180 }.suffix(8).map {
            ["request": $0.user, "answer": $0.response]
        }
    }
}
