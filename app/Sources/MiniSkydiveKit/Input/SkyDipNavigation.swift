import Foundation

/// A user can name a breadcrumb trail in one breath. Parse only the committed
/// request. A page, answer or suggestion can never add a step to this path.
package struct SkyDipNavigation: Equatable, Sendable {
    package let labels: [String]
    package let field: String

    private static let prefix = ["open ", "go into ", "go through ", "go to ", "navigate to ", "navigate through ",
                                 "follow ", "drill into ", "browse ", "look in ", "visit "]
    private static let lookup = ["look up ", "find ", "locate ", "get ", "check "]
    private static let skip: Set<Substring> = [
        "if","unless","or","before","after","while","instead","except","skip","avoid","without","ignore",
        "no","not","never","don","dont","cannot","actually","cancel","stop","how","whether","otherwise",
        "cheapest","lowest","highest","latest","oldest","newest","first","last","every","all","best",
        "type","write","replace","paste","execute","sign","verification","secret","login","credentials"
    ]
    private static let trailing = try! NSRegularExpression(
        pattern: #"(?i)(?:,\s*|\s+)(?:and\s+then|then|and)\s+(?:give|read|show|tell|return|report|get|check|find|look up)\s+"#)
    private static let delimiter = try! NSRegularExpression(
        pattern: #"(?i)\s*(?:→|›|»)\s*|\s+[>/]\s+|(?:,\s*|\s+)(?:and\s+then|then)\s+"#)
    private static let suffix = try! NSRegularExpression(
        pattern: #"(?i)[.,]\s*(?:(?:give|return|reply with|answer with|report)\s+)?(?:(?:only|just)\s+(?:the\s+)?(?:value|answer|number|code|name|id|result)|(?:the\s+)?(?:value|answer|number|code|name|id|result)\s+(?:only|alone))$"#)
    private static let nav = ["open ", "choose ", "select ", "click on ", "click ", "go into ", "go to "]

    package static func parse(_ source: String, validate: Bool = true) -> Self? {
        guard source.utf8.count <= 1200,
              !source.contains(where: { "\n\r;?!:\"“”".contains($0) }) else { return nil }
        var text = source.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        let lower = text.lowercased()
        let leading = prefix.first(where: lower.hasPrefix)
        let finding = lookup.first(where: lower.hasPrefix)
        guard leading != nil || finding != nil, skip.isDisjoint(with: lower.split { !$0.isLetter }) else { return nil }
        if let m = suffix.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(m.range, in: text) { text.removeSubrange(range) }
        let path: String
        var field: String
        if let leading {
            text.removeFirst(leading.count)
            guard let match = trailing.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
                  let range = Range(match.range, in: text) else { return nil }
            path = String(text[..<range.lowerBound])
            field = String(text[range.upperBound...])
            if leading == "open ", SkyDipApplications.resolve(path) != nil || SkyDipProfile.parse("open " + path) != nil {
                return nil
            }
        } else if let finding {
            text.removeFirst(finding.count)
            guard let range = text.range(of: #"(?i)\s+(?:by following|by going to|under|inside|via|through)\s+"#,
                                        options: .regularExpression) else { return nil }
            field = String(text[..<range.lowerBound])
            path = String(text[range.upperBound...])
        } else { return nil }
        while let word = ["only ", "just ", "me ", "the ", "its "].first(where: field.lowercased().hasPrefix) {
            field.removeFirst(word.count)
        }
        let fieldWords = field.lowercased().split { !$0.isLetter && !$0.isNumber }
        guard (1...7).contains(fieldWords.count), !fieldWords.contains(where: {
            ["then","and","open","click","select","press","go","read","find","get","from","via","under","over"].contains($0)
        }), field.allSatisfy({ $0.isLetter || $0.isNumber || " -_".contains($0) }),
           SkyDipInput.safeLabel(field) else { return nil }
        let parts = delimiter.stringByReplacingMatches(in: path, range: NSRange(path.startIndex..., in: path),
                                                        withTemplate: "\n").components(separatedBy: "\n")
        guard (1..<SkyDipStep.maxSteps).contains(parts.count) else { return nil }
        var labels = [String]()
        for (index, part) in parts.enumerated() {
            var label = part.trimmingCharacters(in: .whitespaces)
            if index > 0, let verb = nav.first(where: label.lowercased().hasPrefix) { label.removeFirst(verb.count) }
            let terms = label.lowercased().split { !$0.isLetter && !$0.isNumber }
            guard (1...9).contains(terms.count), label.count <= 96,
                  !terms.contains(where: { ["then","and","open","select","click","press","give","read"].contains($0) }),
                  label.allSatisfy({ $0.isLetter || $0.isNumber || " .-_&'’()".contains($0) }),
                  !validate || SkyDipInput.safeLabel(label) else { return nil }
            labels.append(label)
        }
        return Self(labels: labels, field: field)
    }
}
