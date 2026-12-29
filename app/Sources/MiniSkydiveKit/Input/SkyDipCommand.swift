import CoreGraphics
import Foundation

/// Only committed user text reaches this grammar. A nil result needs interpretation.
/// A blocked result is final and must never be retried through a model.
public enum SkyDipCommand: Equatable, Sendable {
    case stop, pause, clearMarks
    case nextTab, previousTab, newTab
    case selectTab(SkyDipTabChoice)
    case windows(SkyDipWindowChoice)
    case raiseWindow(SkyDipTarget)
    case reviewed(SkyDipReviewedControl)
    case web(SkyDipWebRequest)
    case browserBack, browserForward
    case closeTab, closeWindow(String?), quitApp(String)
    case selectProfile(SkyDipProfile, String)
    case find(String)
    case scroll(Int) // positive down, negative up
    case openApp(String) // allowlisted bundle identifier
    case calculate(Int, Int) // bounded integer multiplication
    case click(CGPoint, String) // global Quartz point and exact accessible label
    case draft(String)
    // Desk authorizes these separately. None are reachable from the text grammar.
    case press(SkyDipCandidate)
    case focus(SkyDipCandidate)
    case fill(SkyDipCandidate, String)
    case replace(SkyDipFieldSnapshot, String)
    case gesture(SkyDipGesture)
    case tap(CGPoint, String)
    case blocked(String)

    static let browsers: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome",
        "com.google.Chrome.canary", "org.mozilla.firefox", "com.microsoft.edgemac",
        "com.brave.Browser", "company.thebrowser.Browser", "org.chromium.Chromium",
        "app.zen-browser.zen", "com.vivaldi.Vivaldi"
    ]
    static let apps = [
        "safari": "com.apple.Safari", "chrome": "com.google.Chrome",
        "google chrome": "com.google.Chrome", "firefox": "org.mozilla.firefox",
        "brave": "com.brave.Browser", "arc": "company.thebrowser.Browser",
        "edge": "com.microsoft.edgemac", "microsoft edge": "com.microsoft.edgemac",
        "calculator": "com.apple.calculator", "notes": "com.apple.Notes",
        "finder": "com.apple.finder", "calendar": "com.apple.iCal",
        "textedit": "com.apple.TextEdit", "text edit": "com.apple.TextEdit",
        "mail": "com.apple.mail", "preview": "com.apple.Preview",
        "reminders": "com.apple.reminders", "music": "com.apple.Music",
        "maps": "com.apple.Maps", "messages": "com.apple.MobileSMS",
        "numbers": "com.apple.iWork.Numbers", "pages": "com.apple.iWork.Pages",
        "excel": "com.microsoft.Excel", "microsoft excel": "com.microsoft.Excel",
        "word": "com.microsoft.Word", "microsoft word": "com.microsoft.Word",
        "keynote": "com.apple.iWork.Keynote"
    ]

    public static func parse(_ text: String) -> SkyDipCommand? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw.utf8.count <= 8192 else { return .blocked("Enter one short command.") }
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".!… "))
        var phrase = trimmed.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if phrase.lowercased().hasPrefix("please ") { phrase.removeFirst(7) }
        let lower = phrase.lowercased().replacingOccurrences(of: "’", with: "'")
        switch lower {
        case "stop", "stop now", "cancel", "cancel that", "never mind", "nevermind": return .stop
        case "pause", "pause listening", "privacy pause": return .pause
        case "clear marks", "clear the marks", "clear annotations", "clear the annotations": return .clearMarks
        default: break
        }

        // Literal dictation cannot turn into a launch, shortcut or submission.
        var original = raw
        if original.lowercased().hasPrefix("please ") { original.removeFirst(7) }
        for prefix in ["type the words ", "write the words ", "type the word ", "write the word ", "type ", "dictate "] {
            if original.lowercased().hasPrefix(prefix) {
                let literal = String(original.dropFirst(prefix.count))
                return validDraft(literal) ? .draft(literal) : .blocked("Use a short, single-line draft.")
            }
        }
        let words = lower.split(whereSeparator: { !$0.isLetter && $0 != "'" })
        let first = words.first ?? ""
        let question = raw.contains("?") ||
            ["how", "why", "who", "where", "what", "when", "should", "would", "could", "can", "is"].contains(first)
        // "Open" can be a status and "Send" a button in a question. Keep
        // declarative questions on the read-only path, without a tool verb.
        if ["which", "what", "when", "who", "where", "why"].contains(first),
           !raw.contains("\n"), !raw.contains(";"), !words.contains("then") { return nil }
        if question && !words.contains(where: { ["open", "launch", "switch", "click", "send", "press", "run"].contains($0) }) {
            return nil // app permits only read-only model answers to questions
        }
        if question || raw.contains("\n") || raw.contains(";") ||
            raw.hasPrefix("\"") || raw.hasPrefix("“") || raw.hasPrefix("'") ||
            words.contains(where: { ["never", "don't", "dont", "cannot", "can't", "won't", "not"].contains($0) }) ||
            lower.hasPrefix("do not ") || lower.hasPrefix("not ") || lower.hasPrefix("no ") {
            return .blocked("I won't act on a quotation, question or negated request.")
        }
        switch lower {
        case "next tab", "switch tab", "switch tabs", "switch to next tab", "switch to the next tab",
             "switch a tab", "switch the tab", "change tabs", "next browser tab",
             "switch to the next browser tab", "tab right",
             "go to the next tab", "go to next tab", "move to the next tab": return .nextTab
        case "previous tab", "prev tab", "switch to previous tab", "switch to the previous tab",
             "previous browser tab", "tab left",
             "go to previous tab", "go to the previous tab", "back one tab": return .previousTab
        case "new tab", "open new tab", "open a new tab", "new browser tab",
             "open a new browser tab", "open a new tab and focus search",
             "open a new browser tab and focus search": return .newTab
        case "find", "find on page", "find in page": return .find("")
        case "go back", "go back a page", "previous page", "browser back": return .browserBack
        case "go forward", "go forward a page", "browser forward": return .browserForward
        case "close this window", "close the window", "close window", "close the current window",
             "close this app", "close the current app": return .closeWindow(nil)
        case "close this tab", "close the tab", "close tab", "close the current tab",
             "close current tab", "close this browser tab": return .closeTab
        default: break
        }
        if let tab = SkyDipTabChoice.parse(lower) { return .selectTab(tab) }
        if !lower.contains(" then "), !lower.contains(" and "),
           ["tab ", "go to tab ", "switch to tab ", "select tab ", "jump to tab "].contains(where: lower.hasPrefix) {
            return .blocked("Try “switch to tab three” or “go to the Calendar tab”.")
        }
        if lower.hasPrefix("find ") {
            let query = String(phrase.dropFirst(5))
            return query.count <= 160 && validDraft(query) ? .find(query) : .blocked("Use a short search term.")
        }
        if lower.hasPrefix("scroll ") {
            let parts = lower.split(separator: " ")
            let amounts = ["a little": 1, "a bit": 1, "a little bit": 1, "slightly": 1,
                           "a tiny bit": 1, "a lot": 3]
            // Spoken adverbs fit on either side of the direction. Consume
            // the entire phrase so a second clause can never be discarded.
            if parts.last == "up" || parts.last == "down",
               let n = amounts[parts.dropFirst().dropLast().joined(separator: " ")] {
                return .scroll(parts.last == "down" ? n : -n)
            }
            if parts.count >= 2, parts[1] == "up" || parts[1] == "down" {
                let counts = ["": 1, "once": 1, "twice": 2, "one time": 1, "two times": 2,
                              "three times": 3, "four times": 4, "five times": 5,
                              "1 time": 1, "2 times": 2, "3 times": 3, "4 times": 4, "5 times": 5]
                let amount = parts.dropFirst(2).joined(separator: " ")
                if let n = counts[amount] ?? amounts[amount] {
                    return .scroll(parts[1] == "down" ? n : -n)
                }
                if parts.last == "times" { return .blocked("Choose one to five scrolls.") }
            }
        }
        for prefix in ["open calculator and calculate ", "open calculator and multiply ", "calculate ", "multiply "] {
            guard lower.hasPrefix(prefix) else { continue }
            let expression = String(lower.dropFirst(prefix.count))
                .replacingOccurrences(of: "×", with: " * ")
                .replacingOccurrences(of: "*", with: " * ")
                .replacingOccurrences(of: "x", with: " * ")
            let parts = expression.split(separator: " ")
            if parts.count == 3, ["*", "times", "by"].contains(parts[1]),
               let a = Int(parts[0]), let b = Int(parts[2]), validProduct(a, b) {
                return .calculate(a, b)
            }
        }
        for prefix in ["close ", "quit ", "exit "] where lower.hasPrefix(prefix) {
            var name = String(lower.dropFirst(prefix.count))
            if prefix == "close ", name.hasSuffix(" window") {
                name.removeLast(7)
                if name.hasPrefix("the ") { name.removeFirst(4) }
            }
            if let id = SkyDipApplications.resolve(name) {
                return prefix == "close " ? .closeWindow(id) : .quitApp(id)
            }
        }
        for prefix in ["open ", "launch ", "switch to ", "start "] where lower.hasPrefix(prefix) {
            let name = String(lower.dropFirst(prefix.count))
            if let bundle = SkyDipApplications.resolve(name) { return .openApp(bundle) }
            let correction = name.split(whereSeparator: { $0.isWhitespace || ",.…".contains($0) })
            if let pivot = correction.firstIndex(of: "actually") {
                var replacement = correction.dropFirst(pivot + 1)
                if replacement.first == "open" { replacement = replacement.dropFirst() }
                guard apps[correction.prefix(pivot).joined(separator: " ")] != nil,
                      let bundle = apps[replacement.joined(separator: " ")] else {
                    return .blocked("Which app should I open?")
                }
                return .openApp(bundle)
            }
        }
        if !words.contains("actually"), let web = SkyDipWebRequest.parse(phrase) { return web }
        if let window = SkyDipWindowChoice.parse(lower) { return .windows(window) }
        if words.contains("actually") || words.contains("terminal") || words.contains("shell") ||
            lower.contains("://") || lower.hasPrefix("run ") || lower.hasPrefix("write ") {
            return .blocked("Rephrase as one supported action.")
        }
        return nil
    }

    static func validProduct(_ a: Int, _ b: Int) -> Bool {
        (0...9999).contains(a) && (0...9999).contains(b)
    }

    package static func validDraft(_ text: String) -> Bool {
        !text.isEmpty && text.utf16.count <= 2048 &&
            text.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil
    }
}
