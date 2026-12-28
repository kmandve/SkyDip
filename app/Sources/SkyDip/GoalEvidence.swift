import Foundation
import MiniSkydiveKit

/// Only the committed goal can supply an imperative. Strings found in a
/// document can support a read-only result, never become executable text.
enum GoalEvidence {
    static func firstTab(_ goal: String) -> SkyDipCommand? {
        let text = goal.lowercased().trimmingCharacters(in: .whitespaces)
        for separator in [", ", " then ", " and ", ". "] {
            if let split = text.range(of: separator),
               let action = SkyDipCommand.parse(String(text[..<split.lowerBound])) {
                switch action {
                case .nextTab, .previousTab: return action
                default: break
                }
            }
        }
        return nil
    }

    static func duplicate(_ items: [SkyDipCandidate], goal: String) -> String? {
        let words = " " + tokens(goal).joined(separator: " ") + " "
        var seen = Set<String>()
        for item in items {
            let name = tokens(item.label).joined(separator: " ")
            guard !name.isEmpty, words.contains(" " + name + " ") else { continue }
            if !seen.insert(item.role + "\n" + item.key).inserted { return item.label }
        }
        return nil
    }

    private static func tokens(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// A request for one exact labeled value can bypass another inference.
    /// Reject multiple matches, explanatory prose, URLs and sensitive labels.
    static func exactAnswer(_ goal: String, lines: [String]) -> String? {
        let request = tokens(goal)
        guard let verb = request.lastIndex(where: { ["reply", "answer", "return", "report", "give"].contains($0) })
        else { return nil }
        let tail = request.suffix(from: verb + 1)
        let label = tail.drop { ["with", "only", "the", "just", "me"].contains($0) }
        guard tail.contains("only") || tail.contains("just"),
              (1...6).contains(label.count), SkyDipInput.safeLabel(label.joined(separator: " ")) else { return nil }
        var matches = [String]()
        for line in lines {
            let parts = line.split(whereSeparator: { $0.isWhitespace || $0 == ":" })
            guard let last = parts.last, tokens(parts.dropLast().joined(separator: " ")) == Array(label) else { continue }
            guard (1...48).contains(last.count),
                  last.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
            matches.append(String(last))
        }
        return matches.count == 1 ? matches[0] : nil
    }

    static func comparison(_ goal: String) -> Bool {
        let words = Set(tokens(goal))
        return !words.isDisjoint(with: ["cheapest", "smallest", "largest", "least", "lowest", "highest",
                                         "minimum", "maximum", "best", "compare", "fastest", "earliest", "latest"])
    }

    /// Rank only when clipping is necessary, keeping neighbors of a matching
    /// line together and retaining the original reading order within a tier.
    static func prioritized(_ lines: [String], for goal: String, bytes: Int) -> [String] {
        guard lines.reduce(0, { $0 + $1.utf8.count + 4 }) > bytes else { return lines }
        let keys = Set(tokens(goal).filter { $0.count > 3 || $0.first?.isNumber == true })
        let direct = Set(lines.indices.filter { !keys.isDisjoint(with: tokens(lines[$0])) })
        let adjacent = Set(direct.flatMap { [$0 - 1, $0 + 1] }).subtracting(direct)
        return direct.sorted().map { lines[$0] } + lines.indices.filter(adjacent.contains).map { lines[$0] }
            + lines.indices.filter { !direct.contains($0) && !adjacent.contains($0) }.map { lines[$0] }
    }
}
