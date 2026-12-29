import Foundation

/// Only a committed request can supply a position or a title. Match against
/// browser chrome, never links, page tabs, history or other browser windows.
public enum SkyDipTabChoice: Equatable, Sendable {
    case position(Int)
    case last
    case other
    case title(String)

    private static let ordinals = ["first", "second", "third", "fourth", "fifth", "sixth",
                                   "seventh", "eighth", "ninth", "tenth", "eleventh", "twelfth"]
    private static let cardinal = ["one", "two", "three", "four", "five", "six",
                                   "seven", "eight", "nine", "ten", "eleven", "twelve"]

    static func parse(_ text: String) -> Self? {
        guard text.utf8.count <= 220, text.contains("tab"),
              ![" and ", " then ", " if ", " or ", " actually ", " unless "].contains(where: text.contains)
        else { return nil }
        var phrase = text
        var directed = false
        for prefix in ["switch to ", "go to ", "take me to ", "select ", "jump to ", "show ",
                       "switch back to ", "go back to ", "take me back to "] where phrase.hasPrefix(prefix) {
            phrase.removeFirst(prefix.count)
            directed = true
            break
        }
        if directed {
            if phrase.hasPrefix("the ") { phrase.removeFirst(4) }
            else if phrase.hasPrefix("my ") { phrase.removeFirst(3) }
        }
        for prefix in ["browser tab ", "tab "] where phrase.hasPrefix(prefix) {
            var target = String(phrase.dropFirst(prefix.count))
            for lead in ["called ", "named ", "titled "] where directed && target.hasPrefix(lead) {
                target.removeFirst(lead.count)
                return titleIsValid(target) ? .title(target) : nil
            }
            for lead in ["showing ", "containing ", "with ", "that has "] where directed && target.hasPrefix(lead) {
                target.removeFirst(lead.count)
                if target.hasPrefix("my ") { target.removeFirst(3) }
                else if target.hasPrefix("the ") { target.removeFirst(4) }
                return titleIsValid(target) ? .title(target) : nil
            }
            if target.hasPrefix("number ") { target.removeFirst(7) }
            if target.hasPrefix("#") { target.removeFirst() }
            if let n = cardinal.firstIndex(of: target) { return .position(n + 1) }
            if let n = number(target) { return .position(n) }
            return nil
        }
        guard directed, phrase.hasSuffix(" tab") else { return nil }
        let value = String(phrase.dropLast(phrase.hasSuffix(" browser tab") ? 12 : 4))
        if value == "last" || value == "rightmost" { return .last }
        if value == "other" { return .other }
        if value == "leftmost" { return .position(1) }
        if let n = ordinals.firstIndex(of: value) { return .position(n + 1) }
        if value.count >= 3, let n = number(String(value.dropLast(2))) {
            let suffix = (11...13).contains(n) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th"
            return value.hasSuffix(suffix) ? .position(n) : nil
        }
        guard !value.allSatisfy(\.isNumber), !["previous", "next", "new", "last", "current", "another", "a", "this"].contains(value),
              titleIsValid(value) else { return nil }
        return .title(value)
    }

    private static func number(_ value: String) -> Int? {
        guard let n = Int(value), (1...100).contains(n), value == String(n) else { return nil }
        return n
    }

    var valid: Bool {
        switch self {
        case .position(let n): return (1...100).contains(n)
        case .last, .other: return true
        case .title(let label): return Self.titleIsValid(label)
        }
    }

    private static func titleIsValid(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 96 && value.contains(where: \.isLetter)
            && !value.contains("://") && !value.contains("?")
            && !value.unicodeScalars.contains(where: { $0.properties.isBidiControl || CharacterSet.controlCharacters.contains($0) })
    }

    func resolve(_ labels: [String], selected: Int? = nil) throws -> Int {
        guard valid, !labels.isEmpty, labels.count <= 100 else { throw SkyDipBlock.invalid }
        switch self {
        case .position(let n):
            guard n <= labels.count else { throw SkyDipBlock.invalid }
            return n - 1
        case .last: return labels.count - 1
        case .other:
            guard labels.count == 2, let selected, labels.indices.contains(selected) else { throw SkyDipBlock.ambiguous }
            return 1 - selected
        case .title(let title):
            let names = labels.map(SkyDipCandidate.normalized)
            guard !names.contains("") else { throw SkyDipBlock.ambiguous }
            let needle = SkyDipCandidate.normalized(title)
            var indices = names.indices.filter { names[$0] == needle }
            if indices.isEmpty, needle.count >= 3 {
                // Keep word boundaries. A request for “git” must never match “GitHub”.
                let terms = needle.split { !$0.isLetter && !$0.isNumber }
                guard !terms.isEmpty, terms.joined(separator: " ") == needle else { throw SkyDipBlock.invalid }
                let phrase = " " + needle + " "
                indices = names.indices.filter { index in
                    let words = names[index].split { !$0.isLetter && !$0.isNumber }
                    return (" " + words.joined(separator: " ") + " ").contains(phrase)
                }
            }
            guard let index = indices.first else { throw SkyDipBlock.invalid }
            guard indices.count == 1 else { throw SkyDipBlock.ambiguous }
            return index
        }
    }
}
