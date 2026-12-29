import Foundation
import MiniSkydiveKit

/// Only the committed goal can supply an imperative. Strings found in a
/// document can support a read-only result, never become executable text.
enum GoalEvidence {
    /// An explicit same-window lookup can fill an identifier before the
    /// planner picks a result. Reject instructions, secrets, constraints,
    /// ambiguity and numeric-only values that could be a one-time code.
    static func lookupValue(_ goal: String, field: String, lines: [String]) -> String? {
        let words = tokens(goal), label = tokens(field)
        let ignored: Set<String> = ["no", "not", "never", "if", "unless", "without", "except", "skip", "but",
            "instead", "before", "after", "another", "other", "don", "different", "ignore", "avoid", "won", "excepting", "excluding", "doesn", "didn", "isn"]
        let text = " " + words.joined(separator: " ") + " "
        guard (1...5).contains(label.count), !goal.contains("?"), !goal.contains(";"),
              ignored.isDisjoint(with: words),
              ["id", "identifier", "number", "tag", "reference", "sku"].contains(label.last ?? ""),
              [" use the ", " use ", " use my "].contains(where: { text.hasPrefix($0 + label.joined(separator: " ") + " ") }),
              [" to look up ", " to search ", " to find ", " to check "].contains(where: text.contains),
              let value = value(for: field, lines: lines), value.contains(where: \.isNumber),
              value.contains(where: \.isLetter), value.allSatisfy(\.isASCII),
              canTransfer(value, field: field, goal: goal, lines: lines) else { return nil }
        return value
    }

    /// Permit a short *data* value from a labeled row when the user
    /// explicitly asks to use it. Other edits need literal input or review.
    static func canTransfer(_ value: String, field: String, goal: String, lines: [String]) -> Bool {
        let request = tokens(goal)
        let label = tokens(field)
        guard !label.isEmpty, label.count <= 6, SkyDipInput.safeLabel(field), SkyDipInput.safeLabel(value),
              !request.filter({ ["use", "copy", "enter", "put", "fill", "transfer"].contains($0) }).isEmpty,
              (" " + request.joined(separator: " ") + " ").contains(" " + label.joined(separator: " ") + " "),
              value.count <= 64, !value.isEmpty, value.first?.isLetter == true || value.first?.isNumber == true,
              value.allSatisfy({ $0.isLetter || $0.isNumber || "-_. ".contains($0) }),
              label.allSatisfy({ !["key", "code", "secret", "access", "pass", "login", "phone", "email", "verification"].contains($0) })
        else { return false }
        let matches = Set(lines.compactMap { line -> String? in
            guard let colon = line.firstIndex(of: ":"), tokens(String(line[..<colon])) == label else { return nil }
            return String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        })
        return matches == Set([value])
    }

    static func forMemory(_ lines: [String], goal: String) -> [String] {
        let safe = lines.filter { line in
            !SkyVision.containsURL(line) && !line.contains("@") &&
            !tokens(line).contains(where: { ["credential", "password", "pin", "passcode", "token", "secret",
                                              "verification", "account", "authenticator", "payment", "card"].contains($0) })
        }
        return prioritized(safe, for: goal, bytes: 720)
    }
    static func firstTab(_ goal: String) -> SkyDipCommand? {
        let text = goal.lowercased().trimmingCharacters(in: .whitespaces)
        for prefix in ["in the ", "on the "] where text.hasPrefix(prefix) {
            let rest = text.dropFirst(prefix.count)
            for (start, action) in [("previous tab", SkyDipCommand.previousTab), ("next tab", .nextTab)]
                where rest.hasPrefix(start + ", ") || rest.hasPrefix(start + " ") {
                return action
            }
        }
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
    static func requestedLabel(_ goal: String) -> String? {
        if let navigation = SkyDipNavigation.parse(goal) { return navigation.field }
        let request = tokens(goal)
        guard let verb = request.lastIndex(where: { ["reply", "answer", "return", "report", "give"].contains($0) })
        else { return nil }
        let tail = request.suffix(from: verb + 1)
        let label = tail.drop { ["with", "only", "the", "just", "me", "its"].contains($0) }
        let name = label.joined(separator: " ")
        guard tail.contains("only") || tail.contains("just"),
              (1...6).contains(label.count), SkyDipInput.safeLabel(name) else { return nil }
        return name
    }

    static func exactAnswer(_ goal: String, lines: [String]) -> String? {
        guard let label = requestedLabel(goal) else { return nil }
        return value(for: label, lines: lines)
    }

    static func value(for label: String, lines: [String]) -> String? {
        let expected = tokens(label)
        let short = expected.count > 1 && expected.last == "number" ? Array(expected.dropLast()) : []
        var matches = [String]()
        for line in lines {
            let parts = line.split(whereSeparator: { $0.isWhitespace || $0 == ":" })
            guard let last = parts.last else { continue }
            let key = tokens(parts.dropLast().joined(separator: " "))
            if key != expected {
                guard !short.isEmpty, key == short else { continue }
                guard last.allSatisfy({ $0.isNumber && $0.isASCII }) else { return nil }
            }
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
            || ["most expensive", "most recent", "least recent", "newest", "oldest"]
                .contains(where: goal.localizedCaseInsensitiveContains)
    }

    /// Add arithmetic to the evidence for price comparisons. Limit this to
    /// single, explicit additions. Never evaluate source text or infer taxes,
    /// percentage discounts, currencies or missing costs.
    static func sums(_ lines: [String]) -> [String] {
        let locale = Locale(identifier: "en_US_POSIX")
        return lines.map { line in
            guard !line.contains("%"), !line.contains("://"), !line.contains("-") else { return line }
            let words = line.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
            let signs = words.indices.filter { words[$0] == "plus" || words[$0] == "+" }
            guard signs.count == 1, let sign = signs.first, sign > 0, sign + 1 < words.count,
                  words.filter({ $0.contains(where: \.isNumber) }).count == 2 else { return line }
            func quantity(_ text: String) -> (Decimal, String)? {
                let unit = String(text.prefix { "$€£".contains($0) })
                let value = String(text.dropFirst(unit.count))
                let parts = value.components(separatedBy: ".")
                guard unit.count <= 1, parts.count <= 2, (1...9).contains(parts[0].count),
                      parts.count == 1 || (1...2).contains(parts[1].count),
                      parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
                      let number = Decimal(string: value, locale: locale) else { return nil }
                return (number, unit)
            }
            guard let (a, u) = quantity(words[sign - 1]), let (b, v) = quantity(words[sign + 1]), u == v else { return line }
            return line + " [sum " + u + NSDecimalNumber(decimal: a + b).stringValue + "]"
        }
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
