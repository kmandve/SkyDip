import Foundation
import MiniSkydiveKit

/// A complete, small block of named lists. Values keep their original spelling,
/// punctuation and case. Don't conflate a display name, an ID or a substring.
private struct ListedItems {
    let rows: [[String]]
    var common: [String] {
        let shared = rows.dropFirst().reduce(Set(rows[0])) { $0.intersection($1) }
        return rows[0].filter(shared.contains)
    }

    init?(_ lines: [String]) {
        guard (2...8).contains(lines.count) else { return nil }
        var labels = Set<String>(), groups = [[String]]()
        for line in lines {
            guard line.utf8.count <= 240, !line.contains(where: \.isNewline),
                  let colon = line.firstIndex(of: ":") else { return nil }
            let label = line[..<colon].trimmingCharacters(in: .whitespaces)
            let values = line[line.index(after: colon)...].split(separator: ",", omittingEmptySubsequences: false)
            guard Self.item(label), labels.insert(label.lowercased()).inserted,
                  (2...24).contains(values.count) else { return nil }
            var unique = [String]()
            for value in values {
                let item = value.trimmingCharacters(in: .whitespaces)
                guard Self.item(item) else { return nil }
                if !unique.contains(item) { unique.append(item) }
            }
            groups.append(unique)
        }
        rows = groups
    }

    private static func item(_ text: String) -> Bool {
        guard (1...48).contains(text.count), text.first?.isLetter == true,
              text.allSatisfy({ $0.isLetter || $0.isNumber || " -_'’".contains($0) }),
              text.split(separator: " ").count <= 4, !SkyDipIntent.startsAction(text),
              SkyDipInput.safeLabel(text) else { return false }
        let words = Set(text.lowercased().split(separator: " "))
        return words.isDisjoint(with: ["more", "others", "etc", "partial", "truncated", "ignore", "including",
                                      "except", "excluding", "and", "or", "not", "none", "other", "remaining"])
    }
}

extension GoalEvidence {
    /// These are advisory candidates for questions with additional criteria.
    /// A list item never becomes an input target or a new instruction.
    static func commonItems(_ question: String, lines: [String]) -> [String]? {
        let words = Set(question.lowercased().split { !$0.isLetter })
        guard !words.isDisjoint(with: ["both", "shared", "common", "overlap", "intersection"]),
              !words.contains("both") || lines.count == 2,
              let result = ListedItems(lines)?.common, !result.isEmpty,
              result.joined(separator: ", ").utf8.count <= 380 else { return nil }
        return result
    }

    static func listAnswer(_ question: String, _ lines: [String]) -> String? {
        guard question.contains("list"), let sets = ListedItems(lines) else { return nil }
        let request = question.trimmingCharacters(in: CharacterSet(charactersIn: ".?! "))
            .replacingOccurrences(of: "’", with: "'")
        let values: [String]
        switch request {
        case "which items appear in all lists", "what do all the lists have in common",
             "what do all lists have in common", "list the common items", "which items are in every list":
            values = sets.common
        case "how many items are in every list", "how many items are in all lists":
            return String(sets.common.count)
        default:
            guard sets.rows.count == 2 else { return nil }
            switch request {
            case "what do both lists have in common", "what do these two lists have in common",
                 "which items are in both lists", "what's on both lists", "what's in both lists",
                 "which items appear in both lists", "what is in both lists": values = sets.common
            case "how many items are in both lists", "how many items appear in both lists":
                return String(sets.common.count)
            case "what is on the first list but not the second", "what's only in the first list":
                values = sets.rows[0].filter { !sets.rows[1].contains($0) }
            case "what is on the second list but not the first", "what's only in the second list":
                values = sets.rows[1].filter { !sets.rows[0].contains($0) }
            default: return nil
            }
        }
        return values.isEmpty ? "No matching items in the visible lists." : values.joined(separator: ", ")
    }
}
