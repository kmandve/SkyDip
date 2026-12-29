import AppKit
import Foundation

/// Run only on the user's committed words. Do not interpret quoted text,
/// content from the desktop or model output as an app command.
public enum SkyDipIntent {
    static let imperatives = [
        "open ", "launch ", "bring ", "start ", "close ", "quit ", "click ", "choose ", "pick ",
        "select ", "tap ", "switch ", "go to ", "change ", "move to ", "scroll ", "press ",
        "show ", "fill ", "mark ", "highlight ", "tell ", "compare ", "describe ", "explain ",
        "read ", "find ", "search ", "look ", "summarize ", "summarise ", "draft ", "make ",
        "sort ", "filter ", "focus ", "pull up ", "type ", "dictate ", "enter ", "replace ",
        "use ", "check ", "navigate ", "locate ", "organize ", "browse ", "put ", "list ",
        "visit ", "take me to ", "get me to ", "jump to ", "return to ", "google ", "go back", "go forward",
        "expand ", "collapse ", "gather ", "collect ", "arrange ", "explore ", "inspect ",
        "walk through ", "review ", "go through ", "help me ", "pull together ", "extract ", "combine ",
        "move ", "add ", "copy ", "paste ", "update ", "set ", "compose ", "translate ",
        "format ", "clean up ", "turn ", "create ", "jump back to ", "grab ", "get the ", "get my ",
        "track down ", "take a look ", "walk me through ", "scan ", "read through ", "dig into ",
        "figure out ", "pull out ", "look through ", "work through ", "fetch ",
        "right click ", "right-click ", "double click ", "double-click ", "hover ", "drag ",
        "place ", "take the ", "take that ", "take it ", "insert "
    ]

    static func literal(_ text: String) -> Bool {
        ["type ", "write the word ", "write the words ", "dictate "].contains(where: text.lowercased().hasPrefix)
    }

    /// A correction only has authority when spoken by the user. This strips
    /// the conversational preface and leaves names and quoted text intact.
    public static func replacement(in text: String) -> String? {
        let lower = text.lowercased().replacingOccurrences(of: "’", with: "'")
        if lower.hasPrefix("wait for ") || lower.hasPrefix("wait until ") { return nil }
        for prefix in ["no, wait", "no wait", "wait", "actually", "instead", "i meant", "no, i meant",
                       "no i meant", "make that", "change that to", "correction"] {
            guard lower.hasPrefix(prefix + ",") || lower.hasPrefix(prefix + " ") else { continue }
            let value = String(text.dropFirst(prefix.count).drop(while: { $0.isWhitespace || $0 == "," }))
            return value.isEmpty ? nil : canonical(value)
        }
        return nil
    }

    public static func startsAction(_ text: String) -> Bool {
        let lower = text.lowercased()
        return imperatives.contains(where: lower.hasPrefix) ||
            ["next tab", "previous tab", "new tab", "back one tab"].contains(lower)
    }

    public static func canonical(_ original: String) -> String {
        let raw = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.utf8.count <= 4096, !raw.contains("\n"), !raw.contains(";") else { return raw }
        let ends = CharacterSet(charactersIn: " .!,…")
        var value = raw
        if value.lowercased().hasPrefix("hey, ") && startsAction(String(value.dropFirst(5))) {
            value.removeFirst(5)
        }
        // These refer to the user's own destination, never a page suggestion.
        if value.lowercased().hasPrefix("i want the window ") {
            value = "switch to " + value.dropFirst(7)
        }
        for prefix in ["hey sky dip", "hey skydip", "skydip", "sky dip", "please", "go ahead and"] {
            let lower = value.lowercased()
            if lower.hasPrefix(prefix + " ") || lower.hasPrefix(prefix + ",") {
                value = String(value.dropFirst(prefix.count).drop(while: { $0.isWhitespace || $0 == "," }))
                break
            }
        }
        if literal(value) || ["write ", "fill ", "replace ", "enter "].contains(where: value.lowercased().hasPrefix) {
            return value
        }
        for prefix in ["can you ", "could you ", "would you ", "will you ", "i want you to ", "i need you to "] {
            guard value.lowercased().hasPrefix(prefix) else { continue }
            var rest = String(value.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if rest.lowercased().hasPrefix("please ") { rest.removeFirst(7) }
            if let adverb = ["just ", "quickly "].first(where: rest.lowercased().hasPrefix) {
                rest.removeFirst(adverb.count)
            }
            // A direct polite request is different from "Can you tell me how to open …?"
            guard imperatives.contains(where: rest.lowercased().hasPrefix),
                  !rest.lowercased().contains(" if "), !rest.lowercased().contains(" how to "),
                  !rest.lowercased().contains(" whether ") else { return raw }
            value = rest
            if value.hasSuffix("?") { value.removeLast() }
            break
        }
        if literal(value) { return value }
        // Preserve a final dictation clause verbatim. It can contain words
        // such as “then” or “open” without creating a second command.
        for joiner in [" and then ", " then ", " and ", ", "] {
            guard let split = value.range(of: joiner, options: .caseInsensitive) else { continue }
            let tail = String(value[split.upperBound...])
            guard literal(tail) else { continue }
            let head = String(value[..<split.lowerBound]).trimmingCharacters(in: ends)
            if case .openApp = SkyDipCommand.parse(head) { return head + " then " + tail }
        }
        if value.contains("?") { return raw }
        value = value.trimmingCharacters(in: ends)
        // Strip one false start before an exact application name. Never edit
        // the user's text, an arbitrary control title or a second instruction.
        for verb in ["open", "launch", "switch to"] {
            for sep in [" ", ", "] {
                guard value.lowercased().hasPrefix(verb + sep + verb + " ") else { continue }
                let after = String(value.dropFirst(verb.count + sep.count))
                let words = String(after.dropFirst(verb.count + 1))
                let end = words.range(of: #"(?i)(?:, | and | then )"#, options: .regularExpression)
                    .map { $0.lowerBound } ?? words.endIndex
                if SkyDipApplications.resolve(String(words[..<end])) != nil { value = after }
            }
        }
        for suffix in [" please", ", please", " for me", " for me please", " for me, please"] {
            if value.lowercased().hasSuffix(suffix) && imperatives.contains(where: value.lowercased().hasPrefix) {
                value = String(value.dropLast(suffix.count)).trimmingCharacters(in: ends)
            }
        }
        if value.lowercased().hasPrefix("bring "), value.lowercased().hasSuffix(" to the front") {
            value = "open " + value.dropFirst(6).dropLast(13)
        }
        for verb in ["open ", "launch ", "switch to ", "close ", "quit "] where value.lowercased().hasPrefix(verb) {
            var rest = String(value.dropFirst(verb.count))
            if rest.lowercased().hasPrefix("the ") { rest.removeFirst(4) }
            if rest.lowercased().hasSuffix(" app") { rest.removeLast(4) }
            if rest.count + verb.count != value.count, SkyDipApplications.resolve(rest) != nil { value = verb + rest }
        }
        for (prefix, replacement) in [("open up ", "open "), ("pull up ", "open "), ("bring up ", "open "),
                                       ("switch over to ", "switch to "), ("focus ", "switch to "),
                                       ("click on ", "click "), ("tap on ", "click "),
                                       ("tap ", "click "), ("pick ", "choose ")] {
            if value.lowercased().hasPrefix(prefix) {
                value = replacement + value.dropFirst(prefix.count)
                break
            }
        }
        if let lead = ["go to ", "go back to ", "take me to ", "get me to ", "jump to ", "jump back to ",
                       "return to ", "switch to ", "switch back to ", "bring back ", "open my "]
            .first(where: value.lowercased().hasPrefix) {
            var rest = String(value.dropFirst(lead.count))
            if rest.lowercased().hasPrefix("my ") { rest = String(rest.dropFirst(3)) }
            let head = rest.range(of: #"(?i)(?:, | and | then )"#, options: .regularExpression)
                .map { String(rest[..<$0.lowerBound]) } ?? rest
            if SkyDipApplications.resolve(head) != nil { value = "switch to " + rest }
        }
        // 'And' in a title, a search or dictated prose must stay literal.
        if ["open ", "launch ", "switch to ", "start ", "go to ", "go back to "].contains(where: value.lowercased().hasPrefix) {
            for joiner in [" and then ", " then ", " and ", ", "] {
                guard let split = value.range(of: joiner, options: .caseInsensitive) else { continue }
                let head = String(value[..<split.lowerBound]).trimmingCharacters(in: ends)
                let tail = String(value[split.upperBound...]).trimmingCharacters(in: ends)
                guard !tail.isEmpty, imperatives.contains(where: tail.lowercased().hasPrefix) else { continue }
                switch SkyDipCommand.parse(head) {
                case .openApp, .windows: break
                default: continue
                }
                return head + " then " + (tail.lowercased().hasPrefix("click on ") ? "click " + tail.dropFirst(9) : tail)
            }
        }
        return value
    }
}

/// Exact, local application resolution. Only installed, named GUI bundles
/// discovered in Applications directories are added to the built-in aliases.
public enum SkyDipApplications {
    private static let index: [String: String] = {
        var names = [String: Set<String>]()
        let roots = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                     FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        for root in roots {
            let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: root),
                includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
            for url in urls where url.pathExtension.lowercased() == "app" {
                guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                      let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                      bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool != true,
                      SkyDipControls.allows(id) else { continue }
                let name = url.deletingPathExtension().lastPathComponent.lowercased()
                guard name.count > 1, name.count <= 60, !name.contains(" then "),
                      !name.contains(" and "), !name.contains(":") else { continue }
                names[name, default: []].insert(id)
            }
        }
        return names.compactMapValues { $0.count == 1 ? $0.first : nil }
    }()

    public static func warm() { _ = index.count }

    public static func resolve(_ name: String) -> String? {
        let key = name.lowercased().trimmingCharacters(in: .whitespaces)
        if let builtin = SkyDipCommand.apps[key] { return builtin }
        guard !key.contains(" then "), !key.contains(" and "), !key.contains("actually"),
              !key.contains("://"), !key.contains("/"), !key.contains("\n") else { return nil }
        return index[key]
    }

    static func allowed(_ id: String) -> Bool {
        SkyDipControls.allows(id) && (SkyDipCommand.apps.values.contains(id) || index.values.contains(id))
    }
}

public enum SkyDipProfile: Equatable, Sendable {
    case owner, named(String)

    public static func parse(_ part: String) -> Self? {
        let text = SkyDipIntent.canonical(part)
        let lower = text.lowercased()
        guard let verb = ["click ", "choose ", "select ", "open ", "press "].first(where: lower.hasPrefix) else { return nil }
        var name = String(text.dropFirst(verb.count)).trimmingCharacters(in: .whitespaces)
        if name.lowercased().hasPrefix("on ") { name.removeFirst(3) }
        if name.lowercased().hasPrefix("the ") { name.removeFirst(4) }
        let request = name.lowercased()
        if ["my profile", "my chrome profile", "profile with my name", "profile with my name on it",
            "profile that has my name", "profile that has my name on it", "profile with my name in it",
            "profile with my name on there", "profile with my name it",
            "one with my name on it", "my personal profile"].contains(request) {
            return .owner
        }
        for prefix in ["profile for ", "profile called ", "profile named ", "profile with the name ",
                       "profile that says ", "profile with ", "profile "] where request.hasPrefix(prefix) {
            var target = String(name.dropFirst(prefix.count))
            if target.lowercased().hasSuffix(" on it") { target.removeLast(6) }
            if SkyDipInput.safeLabel(target), target.count <= 80 { return .named(target) }
        }
        if request.hasSuffix(" profile"), request != "a profile" {
            let target = String(name.dropLast(8))
            if SkyDipInput.safeLabel(target) { return .named(target) }
        }
        return nil
    }
}

public struct SkyDipIdentity: Sendable {
    public let name: String
    public init(name: String) { self.name = name.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func words(_ input: String) -> [String] {
        SkyDipCandidate.normalized(input).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Prefer a literal match. A single omitted letter or adjacent inversion
    /// in a given name can resolve only to the owner's exact full name.
    public func index(for profile: SkyDipProfile, among labels: [String]) throws -> Int? {
        let owner = Self.words(name)
        let wanted: [String]
        switch profile {
        case .owner: wanted = owner
        case .named(let phrase): wanted = Self.words(phrase)
        }
        guard !wanted.isEmpty else { throw SkyDipBlock.ambiguous }
        let valid = labels.indices.filter { SkyDipInput.safeLabel(labels[$0]) }
        func find(_ words: [String]) throws -> Int? {
            let matches = valid.filter { index in
                let tokens = Self.words(labels[index])
                if words == tokens { return true }
                guard tokens.count >= words.count, words.count >= 2 else { return false }
                let wrappers: Set<String> = ["profile","chrome","personal","work","google","local","managed","by","open","switch","to"]
                let extras = tokens.filter { !wrappers.contains($0) }
                return extras == words || (tokens.starts(with: words) && tokens.dropFirst(words.count).allSatisfy(wrappers.contains))
            }
            guard matches.count <= 1 else { throw SkyDipBlock.ambiguous }
            return matches.first
        }
        if let match = try find(wanted) { return match }
        guard wanted.count > 1, wanted.count == owner.count, wanted.dropFirst() == owner.dropFirst(),
              wanted[0].count >= 4, wanted[0].first == owner[0].first else { return nil }
        if wanted[0].count + 1 == owner[0].count {
            let full = Array(owner[0])
            for i in 1..<full.count where String(full.prefix(i) + full.dropFirst(i + 1)) == wanted[0] {
                return try find(owner)
            }
            return nil
        }
        guard wanted[0].count == owner[0].count else { return nil }
        var letters = Array(wanted[0])
        for i in 1..<letters.count {
            letters.swapAt(i - 1, i)
            if String(letters) == owner[0] { return try find(owner) }
            letters.swapAt(i - 1, i)
        }
        return nil
    }
}
