import Foundation

/// Short-lived handles, minted only from the native accessibility enumeration.
/// No process name, pid or coordinate supplied by a model is executable.
public struct SkyDipWindow: Equatable, Sendable {
    public let target: SkyDipTarget
    public let app: String
    public let minimized: Bool

    public var name: String {
        let title = target.windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? app : "\(app) · \(title)"
    }
}

public enum SkyDipWindowChoice: Equatable, Sendable {
    public enum Side: Sendable { case left, right, above, below }
    case list, recent, otherApp, other(String?), number(Int), title(String), side(Side)
    case appTitle(String, String)

    private static let numbers = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                                  "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
                                  "eighteen", "nineteen", "twenty"]

    public static func number(in phrase: String) -> Int? {
        var value = phrase.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        for prefix in ["choose ", "pick ", "select ", "go to ", "switch to ", "window ", "number "]
            where value.hasPrefix(prefix) { value.removeFirst(prefix.count) }
        if let index = numbers.firstIndex(of: value) { return index + 1 }
        guard let i = Int(value), (1...80).contains(i), String(i) == value else { return nil }
        return i
    }

    /// Use the fast path for requests that resolve independently of page
    /// contents. More complex goals may instead use the live window picker.
    static func parse(_ raw: String) -> Self? {
        guard raw.utf8.count <= 260, !raw.contains("?"), !raw.contains("://"),
              ![" and ", " then ", " if ", " unless ", " how ", " whether ", " actually ", " or ", " except ", " don't ", " not "]
                .contains(where: raw.contains) else { return nil }
        var phrase = raw
        if ["show windows", "show all windows", "list windows", "show my windows", "show open windows",
            "list open windows", "show all my open windows", "show all open windows", "show my open windows",
            "list all windows", "show me my windows", "show me all my windows", "show me all windows",
            "list my windows", "show window picker", "window picker"].contains(phrase) { return .list }
        var directed = false
        for lead in ["switch back to ", "switch to ", "move to ", "go back to ", "go to ", "take me to ", "take me back to ",
                     "get me to ", "bring back ", "jump back to ", "return to ",
                     "jump to ", "select ", "bring ", "open ", "show ", "choose ", "focus "]
            where phrase.hasPrefix(lead) {
            phrase.removeFirst(lead.count)
            directed = true
            break
        }
        if directed {
            for lead in ["my ", "the ", "that "] where phrase.hasPrefix(lead) { phrase.removeFirst(lead.count) }
            if ["window i was just on", "window i was just in", "window i was just using",
                "window i was on", "window i was in", "window i had open", "window i just left"].contains(phrase) { return .recent }
            if ["app i was just using", "app i was just in", "app i was using", "app i was in",
                "app i just left"].contains(phrase) { return .otherApp }
        }
        switch phrase {
        case "switch windows", "change windows", "previous window", "next window", "last window",
             "switch back", "toggle windows", "toggle between windows", "last open window": return .recent
        case "previous app", "last app", "other app", "next app", "switch apps", "switch applications",
             "previous application", "last application", "switch app", "another app": return .otherApp
        case "other window", "another window": return .other(nil)
        case "window on the left", "window on my left", "left window", "window to the left": return .side(.left)
        case "window on the right", "window on my right", "right window", "window to the right": return .side(.right)
        case "window above", "window above this one": return .side(.above)
        case "window below", "window below this one": return .side(.below)
        default: break
        }
        if phrase.hasPrefix("window "), let n = number(in: phrase) { return .number(n) }
        guard directed else { return nil }
        if let split = phrase.range(of: " window in "),
           let app = SkyDipApplications.resolve(String(phrase[split.upperBound...])),
           case .title(let title) = titleIfValid(String(phrase[..<split.lowerBound])) {
            return .appTitle(app, title)
        }
        if phrase.hasPrefix("other "), phrase.hasSuffix(" window") {
            guard let id = SkyDipApplications.resolve(String(phrase.dropFirst(6).dropLast(7))) else { return nil }
            return .other(id)
        }
        for prefix in ["window titled ", "window named ", "window called ", "window for ",
                       "window with ", "window showing ", "window containing ", "window that has "] {
            guard let cut = phrase.range(of: prefix) else { continue }
            var tail = String(phrase[cut.upperBound...])
            for lead in ["the ", "my "] where tail.hasPrefix(lead) { tail.removeFirst(lead.count) }
            if cut.lowerBound == phrase.startIndex { return titleIfValid(tail) }
            guard let app = SkyDipApplications.resolve(String(phrase[..<cut.lowerBound])),
                  case .title(let title) = titleIfValid(tail) else { return nil }
            return .appTitle(app, title)
        }
        if phrase.hasSuffix(" window") {
            let name = String(phrase.dropLast(7))
            if ["this", "current", "new", "a new", "incognito", "private", "a", "browser"].contains(name) { return nil }
            return titleIfValid(name)
        }
        if ["switch to ", "go back to ", "switch back to ", "take me to ", "bring back ", "get me to ",
            "jump to ", "return to "].contains(where: raw.hasPrefix),
           !phrase.contains(" tab"), !phrase.contains("window"), SkyDipApplications.resolve(phrase) == nil {
            return titleIfValid(phrase)
        }
        return nil
    }

    private static func titleIfValid(_ name: String) -> Self? {
        let value = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”' "))
        guard (2...120).contains(value.count), !value.contains("/"), value.contains(where: \.isLetter),
              SkyDipControls.allows(value), !value.contains(":"), !value.contains("…") else { return nil }
        return .title(value)
    }

    /// Use whole title tokens, including brand names and filenames. Ties
    /// remain visible choices. Directory order is front to back.
    public func choices(_ items: [SkyDipWindow], from source: SkyDipTarget?) -> [SkyDipWindow] {
        let others = items.filter { !(source?.sameIdentity(as: $0.target) ?? false) }
        switch self {
        case .list: return items
        case .number(let n): return n > 0 && n <= items.count ? [items[n - 1]] : []
        case .recent: return Array(others.lazy.filter { !$0.minimized }.prefix(1))
        case .otherApp: return Array(others.lazy.filter { !$0.minimized && $0.target.pid != source?.pid }.prefix(1))
        case .other(let app): return others.filter { app == nil || $0.target.bundleID == app }
        case .appTitle(let app, let query):
            return Self.title(query).choices(items.filter { $0.target.bundleID == app }, from: source)
        case .title(let query):
            func folded(_ name: String) -> String {
                name.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
                             locale: Locale(identifier: "en_US_POSIX"))
                    .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
            }
            let goal = folded(query)
            guard !goal.isEmpty else { return [] }
            if let bundle = SkyDipApplications.resolve(query) { return items.filter { $0.target.bundleID == bundle } }
            let exact = items.filter { folded($0.target.windowTitle) == goal }
            if !exact.isEmpty { return exact }
            return items.filter { (" " + folded($0.name) + " ").contains(" " + goal + " ") }
        case .side(let direction):
            guard let start = source?.bounds else { return [] }
            var best = Double.infinity
            var matches: [SkyDipWindow] = []
            for row in others where !row.minimized {
                let dx = row.target.bounds.midX - start.midX
                let dy = row.target.bounds.midY - start.midY
                let advance: CGFloat, cross: CGFloat
                switch direction {
                case .left: (advance, cross) = (-dx, dy)
                case .right: (advance, cross) = (dx, dy)
                case .above: (advance, cross) = (-dy, dx)
                case .below: (advance, cross) = (dy, dx)
                }
                guard advance > 25, advance > abs(cross) * 0.5 else { continue }
                let distance = Double(advance + abs(cross))
                if distance < best - 8 { best = distance; matches = [row] }
                else if abs(distance - best) <= 8 { matches.append(row) }
            }
            return matches
        }
    }
}
