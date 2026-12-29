import Foundation
import MiniSkydiveKit

/// Attach verifiable relationships to the model's current observation. These
/// annotations can inform ranking but never dispatch input or grant authority.
extension GoalEvidence {
    /// Scope a relationship to a single, already eligible control. Other
    /// controls retain their original IDs. Never map a value to a prefix.
    static func namedChoice(_ request: String, _ controls: [SkyDipCandidate],
                            lines: [String], offered: [Int: SkyDipChoice.Action]) -> Int? {
        let terms = " " + request.lowercased().split { !$0.isLetter }.joined(separator: " ") + " "
        let links = relations(lines)
        let matches = controls.indices.filter { i in
            guard offered[i + 1] == .choose, let names = links[controls[i].key] else { return false }
            return names.contains { name in
                let label = name.lowercased().split { !$0.isLetter }.joined(separator: " ")
                return label.count >= 3 && terms.contains(" " + label + " ")
            }
        }
        return matches.count == 1 ? matches[0] + 1 : nil
    }

    /// An advisory ordering of rows we can compare in like units. Leave
    /// missing or additional criteria for the model. Ties have no winner.
    static func orderedFacts(_ lines: [String], for request: String) -> [String] {
        let goal = request.lowercased()
        guard comparison(goal), lines.count <= 160 else { return [] }
        let low = ["least", "lowest", "cheapest", "smallest", "minimum"].contains(where: goal.contains)
        let high = ["highest", "most expensive", "largest", "maximum"].contains(where: goal.contains)
        guard low != high else { return [] }
        let minimum = capacityMinimum(goal)
        let including = ["including", "total", "delivered", "combined", "with shipping"].contains(where: goal.contains)
        guard minimum != nil || including else { return [] }
        let available = goal.contains("available") || goal.contains("in stock")
        let computed = minimum == nil ? sums(lines) : lines
        var measurements = [(Decimal, String)](), units = Set<String>()
        for i in lines.indices {
            let source = lines[i].lowercased()
            let row = computed[i]
            guard row.count < 160, !SkyVision.containsURL(row) else { continue }
            let number: Decimal, unit: String
            if let minimum {
                guard let value = capacity(source), value >= minimum else { continue }
                number = Decimal(value)
                unit = "capacity"
            } else {
                guard row != lines[i], let first = row.range(of: " [sum ", options: .backwards) else { continue }
                var amount = String(row[first.upperBound...].dropLast())
                unit = String(amount.prefix { "$€£".contains($0) })
                amount.removeFirst(unit.count)
                guard let n = Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")) else { return [] }
                number = n
            }
            units.insert(unit)
            if available && ["unavailable", "sold out", "out of stock", "not available", "fully booked"]
                .contains(where: source.contains) { continue }
            measurements.append((number, row))
        }
        guard measurements.count >= 2, units.count == 1 else { return [] }
        measurements.sort { low ? $0.0 < $1.0 : $0.0 > $1.0 }
        guard measurements[0].0 != measurements[1].0 else { return [] }
        return measurements.prefix(5).map(\.1)
    }

    private static func capacity(_ line: String) -> Int? {
        let row = line.lowercased().split(whereSeparator: \.isWhitespace)
        guard row.count >= 2, let value = row.last, let count = Int(value), count >= 0,
              ["seats", "fits", "sleeps", "holds", "capacity:", "accommodates"].contains(row[row.count - 2]) else { return nil }
        return count
    }

    static func relations(_ lines: [String]) -> [String: [String]] {
        var values = [String: Set<String>]()
        var entries = [(String, String, String)]()
        for line in lines.prefix(160) where line.count <= 160 {
            let parts = line.components(separatedBy: ":")
            guard parts.count == 2 else { continue }
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            let key = SkyDipCandidate.normalized(name)
            let target = SkyDipCandidate.normalized(value)
            guard !target.isEmpty, name.count <= 48, !key.isEmpty else { continue }
            values[key, default: []].insert(target)
            if name.count <= 40, name.allSatisfy({ $0.isLetter || " -".contains($0) }),
               value.count <= 68, SkyDipInput.safeLabel(name), SkyDipInput.safeLabel(value) {
                entries.append((key, name, target))
            }
        }
        var result = [String: [String]]()
        for (key, label, value) in entries where values[key]?.count == 1 {
            if !(result[value] ?? []).contains(label) { result[value, default: []].append(label) }
        }
        return result
    }

    private static let countNames = ["zero", "one", "two", "three", "four", "five", "six", "seven",
                                     "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen",
                                     "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty"]

    private static func capacityMinimum(_ request: String) -> Int? {
        let words = request.split { !$0.isLetter && !$0.isNumber && $0 != "-" }.map(String.init)
        guard !words.contains("or"), !words.contains("under"), !words.contains("maximum"),
              !request.contains("at most"), !request.contains("up to") else { return nil }
        var candidates = [Int]()
        for i in words.indices where i > 0 && i + 1 < words.count {
            guard let n = Int(words[i]) ?? countNames.firstIndex(of: words[i]), (1...999).contains(n),
                  ["for", "fits", "fit", "seats", "seat", "least", "accommodates", "accommodate", "holds",
                   "hold", "sleeps"].contains(words[i - 1]),
                  ["guests", "people", "persons", "attendees", "seats", "passengers", "adults"].contains(words[i + 1])
            else { continue }
            candidates.append(n)
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    // Accept unambiguous day-relative 24-hour timestamps. Never project
    // missing dates or AM/PM and never break ties using screen order.
    private static func minute(_ source: String) -> Int? {
        let fields = source.lowercased().split(whereSeparator: \.isWhitespace)
        guard fields.count >= 2, let day = fields.first, ["today", "yesterday"].contains(day),
              !fields.contains("am"), !fields.contains("pm") else { return nil }
        let timestamp = fields[1].components(separatedBy: ":")
        guard timestamp.count == 2, timestamp[0].count <= 2, timestamp[1].count == 2,
              let hour = Int(timestamp[0]), (0...23).contains(hour),
              let minute = Int(timestamp[1]), (0...59).contains(minute) else { return nil }
        return (day == "today" ? 1440 : 0) + hour * 60 + minute
    }

    static func annotated(_ lines: [String], for goal: String) -> [String] {
        let request = goal.lowercased()
        var output = comparison(goal) ? sums(lines) : lines
        if ["recent", "newest", "latest", "earliest", "oldest", "chronological"].contains(where: request.contains) {
            let stamps = lines.map(minute)
            let times = stamps.compactMap { $0 }
            if let first = times.min(), let last = times.max(), first != last {
                if times.filter({ $0 == first }).count == 1, let i = stamps.firstIndex(of: first) {
                    output[i] += " [earliest shown]"
                }
                if times.filter({ $0 == last }).count == 1, let i = stamps.firstIndex(of: last) {
                    output[i] += " [latest shown]"
                }
            }
        }
        if let minimum = capacityMinimum(request) {
            for i in lines.indices {
                guard let count = capacity(lines[i]) else { continue }
                output[i] += count < minimum ? " [below \(minimum)]" : " [at least \(minimum)]"
            }
        }
        return output
    }
}
