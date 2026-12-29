import Foundation

extension SkyDipIntent {
    /// Resolve exact app names locally before looking at any screen. A model
    /// can work inside a stage but it never supplies the next application.
    public static func plan(_ raw: String) throws -> [SkyDipStep]? {
        let text = canonical(raw)
        let lower = text.lowercased()
        if let split = text.range(of: " then ", options: .caseInsensitive) {
            let tail = String(text[split.upperBound...])
            if literal(tail), case .openApp(let bundle) = SkyDipCommand.parse(String(text[..<split.lowerBound])),
               case .draft(let literal) = SkyDipCommand.parse(tail) {
                return [.switchTo(bundle), .key(.draft(literal))]
            }
        }
        if text.utf8.count <= 4096, !text.contains("?"), !text.contains("\n"), !text.contains(";"),
           !literal(text), (lower.contains(" in ") || lower.contains(" to ") || lower.contains(" into ")),
           let transfer = SkyDipResultTransfer.plan(text, sourceApp: applicationPrefix) {
            if case .blocked = SkyDipCommand.parse(text) { throw SkyDipBlock.unauthorized }
            return transfer
        }
        guard !text.isEmpty, text.utf8.count <= 4096, !text.contains("?"),
              !text.contains("\n"), !text.contains(";"),
              !["type ", "write the words ", "dictate ", "draft ", "compose ", "rewrite "].contains(where: lower.hasPrefix)
        else { return nil }
        if case .blocked = SkyDipCommand.parse(text) { return nil }
        if lower.hasPrefix("task ") || lower.hasPrefix("task: ") { return try SkyDipStep.steps(text) }
        if SkyDipWorkflow.parse(text) != nil { return nil }
        if let route = SkyDipNavigation.parse(text, validate: false) {
            // Validate all labels before the first click. Never turn an unsafe
            // path into an in-page search or silently skip a protected step.
            guard route.labels.allSatisfy(SkyDipInput.safeLabel) else { throw SkyDipBlock.unauthorized }
            return [.goal(text)]
        }
        // One direct button request uses the one-shot path, including
        // numbered disambiguation, a remembered pointer and OCR fallback.
        if !lower.contains(" then "), SkyDipCommand.parse(text) != nil, !complexSearch(lower) { return nil }

        let clauses = text.replacingOccurrences(of: ", then ", with: " then ", options: .caseInsensitive)
            .replacingOccurrences(of: " and then ", with: " then ", options: .caseInsensitive)
            .replacingOccurrences(of: " then ", with: "\n", options: .caseInsensitive)
            .components(separatedBy: "\n")
        guard clauses.count <= SkyDipStep.maxSteps else { throw SkyDipBlock.limit }
        // Keep a free-form sequence with implied verbs together. The model
        // still cannot launch apps, type arbitrary text, or grant permissions.
        if clauses.count > 1, let first = clauses.first, SkyDipCommand.parse(first) == nil,
           applicationPrefix(first) == nil, looksLikeGoal(lower), !reservedSyntax(lower),
           clauses.dropFirst().allSatisfy({ part in
               let value = canonical(part)
               return !reservedSyntax(value.lowercased()) && !literal(value) &&
                   SkyDipCommand.parse(value) == nil && applicationPrefix(value) == nil
           }), clauses.dropFirst().contains(where: { !looksLikeGoal($0.lowercased()) }) {
            return [.goal(text)]
        }
        var result = [SkyDipStep]()
        var explicit = clauses.count > 1
        var index = 0
        while index < clauses.count {
            var clause = canonical(clauses[index])
            index += 1
            guard !clause.isEmpty, index <= SkyDipStep.maxSteps else { throw SkyDipBlock.invalid }
            if let app = applicationPrefix(clause) {
                result.append(.switchTo(app.id))
                explicit = true
                clause = canonical(app.rest)
                if clause.isEmpty { continue }
            }
            let phrase = clause.lowercased()
            guard !clause.contains("?") else { throw SkyDipBlock.invalid }
            if case .blocked = SkyDipCommand.parse(clause) { throw SkyDipBlock.unauthorized }
            if phrase == "close it", case .switchTo(let bundle) = result.last {
                result.append(.key(.closeWindow(bundle)))
            } else if let profile = SkyDipProfile.parse(clause), !phrase.contains(" and ") {
                result.append(.profile(profile))
            } else if complexSearch(phrase) {
                result.append(.goal(clause))
            } else if let command = SkyDipCommand.parse(clause) {
                switch command {
                case .openApp(let bundle): result.append(.switchTo(bundle))
                case .nextTab, .previousTab, .newTab, .selectTab, .find, .scroll, .closeWindow, .closeTab, .quitApp,
                     .web, .browserBack, .browserForward, .windows:
                    result.append(.key(command))
                case .draft where explicit && index == clauses.count:
                    result.append(.key(command))
                default: throw SkyDipBlock.unauthorized
                }
            } else if ["compare ", "summarize ", "summarise ", "describe ", "explain ", "read ", "tell me "]
                        .contains(where: phrase.hasPrefix) && explicit {
                result.append(.consult(clause))
            } else if looksLikeGoal(phrase) && !reservedSyntax(phrase) {
                result.append(.goal(clause))
            } else if let steps = try SkyDipStep.steps(clause) {
                result.append(contentsOf: steps)
            } else if explicit && ["click ", "select ", "choose "].contains(where: phrase.hasPrefix) {
                let label = String(clause.drop(while: { !$0.isWhitespace })).trimmingCharacters(in: .whitespaces)
                guard SkyDipInput.safeLabel(label) else { throw SkyDipBlock.unauthorized }
                result.append(.press(label))
            } else if explicit {
                throw SkyDipBlock.invalid
            } else { return nil }
            guard result.count <= SkyDipStep.maxSteps else { throw SkyDipBlock.limit }
        }
        return result.isEmpty ? nil : result
    }

    public static func complexSearch(_ text: String) -> Bool {
        guard text.hasPrefix("find ") || text.hasPrefix("find me ") else { return false }
        if SkyDipNavigation.parse(text, validate: false) != nil { return true }
        if text.hasPrefix("find the ") {
            let topic = text.dropFirst("find the ".count)
            if ["highest ", "lowest ", "shortest ", "longest ", "nearest ", "fastest ",
                "slowest ", "earliest ", "last available ", "best ", "largest ", "smallest ",
                "oldest ", "most recent "].contains(where: topic.hasPrefix) { return true }
        }
        if ["find me ", "find my ", "find our ", "find a ", "find an "].contains(where: text.hasPrefix) { return true }
        return [" and ", " email ", " message ", " newest ", " latest ", " most ", " cheapest ", " least ",
                " among ", " first available ", " all ", " from "].contains(where: text.contains)
    }

    private static func applicationPrefix(_ text: String) -> (id: String, rest: String)? {
        let phrase = text.lowercased()
        let patterns = [("in ", ", "), ("use ", " to "), ("open ", " and "), ("launch ", " and "),
                        ("switch to ", " and "), ("start ", " and "), ("open ", " then "),
                        ("switch to ", " then "), ("launch ", " then "), ("start ", " then ")]
        for (prefix, join) in patterns where phrase.hasPrefix(prefix) {
            let tail = String(text.dropFirst(prefix.count))
            guard let range = tail.range(of: join, options: .caseInsensitive),
                  let id = SkyDipApplications.resolve(String(tail[..<range.lowerBound])) else { continue }
            return (id, String(tail[range.upperBound...]))
        }
        // Spoken dictation often omits punctuation after the app name.
        if phrase.hasPrefix("in ") {
            let tail = String(text.dropFirst(3))
            for boundary in tail.indices.filter({ tail[$0] == " " }).prefix(6).reversed() {
                let rest = String(tail[tail.index(after: boundary)...])
                guard imperatives.contains(where: rest.lowercased().hasPrefix),
                      let bundle = SkyDipApplications.resolve(String(tail[..<boundary])) else { continue }
                return (bundle, rest)
            }
        }
        return nil
    }

    private static func reservedSyntax(_ text: String) -> Bool {
        ["open email from ", "open email about ", "open link ", "click link ", "click at ", "copy field ",
         "drag ", "hover ", "shortcut ", "double click ", "right click ", "press command ",
         "click here", "click there", "wait for ", "wait until ", "wait up to "].contains(where: text.hasPrefix)
    }

    private static func looksLikeGoal(_ text: String) -> Bool {
        // Questions and passive narration stay read-only. In particular,
        // “can you explain …” never grants click authority.
        let words = text.split { !$0.isLetter }
        guard let first = words.first,
              !words.contains(where: { ["delete", "install", "purchase", "buy", "send", "transfer", "submit", "pay", "password", "shell", "token"].contains($0) })
        else { return false }
        if ["in the previous tab", "in the next tab", "on the previous tab", "on the next tab",
            "go to the previous tab", "go to the next tab", "scroll down to ", "scroll up to "]
            .contains(where: text.hasPrefix) { return true }
        if first == "use" { return text.contains(" to ") }
        if ["go through ", "go to ", "take a look ", "read through ", "scan ", "track down ", "dig into ",
            "get the ", "get my ", "grab ", "pull out ", "pull together ", "work through ", "fetch ",
            "jump to ", "pin ", "unpin ", "reorder ", "group ", "hide ", "filter out "].contains(where: text.hasPrefix),
           ![" if ", " unless ", " whether ", " how to "].contains(where: text.contains) { return true }
        if first == "put" { return text.contains(" in ") || text.contains(" into ") }
        if first == "dismiss" { return text.hasPrefix("dismiss the ") }
        if ["sort", "filter", "locate", "navigate", "organize", "organise", "arrange", "browse", "search", "look",
            "check", "expand", "collapse", "inspect", "uncheck", "enable", "disable", "toggle", "explore",
            "review", "list", "gather", "collect", "set", "change", "make", "create"].contains(first) { return true }
        if first == "show" { return text.contains(" and ") || text.hasPrefix("show me the ") }
        if first == "open" { return text.hasPrefix("open the ") || text.hasPrefix("open my ") || text.contains(" and ") }
        if ["click", "select", "choose", "press", "fill", "enter"].contains(first) {
            return [" and ", " that ", " which ", " cheapest ", " available ", " earliest ", " latest ",
                    " fastest ", " highest ", " lowest ", " next to ", " above ", " below ", " right of ",
                    " left of ", " first ", " last ", " without ", " under "].contains(where: text.contains)
        }
        return false
    }

    /// Honor exact titles before interpreting articles and accessibility role
    /// words. Do not turn a longer label into a fuzzy substring match.
    public static func matches(_ phrase: String, in candidates: [SkyDipCandidate]) -> [SkyDipCandidate] {
        var key = SkyDipCandidate.normalized(phrase)
        let exact = candidates.filter { $0.key == key }
        if !exact.isEmpty { return exact }
        for prefix in ["on ", "the "] where key.hasPrefix(prefix) {
            key.removeFirst(prefix.count)
            let result = candidates.filter { $0.key == key }
            if !result.isEmpty { return result }
        }
        let roles: [(String, Set<String>)] = [
            (" button", ["AXButton", "AXPopUpButton", "AXRadioButton", "AXDisclosureTriangle"]),
            (" link", ["AXLink"]), (" field", ["AXTextField", "AXComboBox", "AXTextArea"]),
            (" text box", ["AXTextField", "AXTextArea"]), (" checkbox", ["AXCheckBox"]),
            (" tab", ["AXTab", "AXRadioButton"]), (" row", ["AXRow"]),
            (" section", ["AXButton", "AXLink", "AXDisclosureTriangle", "AXRow", "AXTab", "AXRadioButton"])
        ]
        for (suffix, allowed) in roles where key.hasSuffix(suffix) {
            let title = String(key.dropLast(suffix.count))
            return candidates.filter { allowed.contains($0.role) && $0.key == title }
        }
        return []
    }
}
