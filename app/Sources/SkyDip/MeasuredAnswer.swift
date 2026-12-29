import Foundation
import MiniSkydiveKit

/// Answer only when the *entire* requested calculation is supported. The
/// return value is data, never a command. Anything ambiguous follows the
/// normal reasoning path, including explanations and multi-part questions.
extension GoalEvidence {
    static func measuredAnswer(_ goal: String, lines: [String]) -> String? {
        guard (1...100).contains(lines.count), goal.utf8.count <= 1000,
              lines.allSatisfy({ $0.utf8.count <= 240 }) else { return nil }
        let query = goal.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if query.contains("minutes"), let gap = intervalGap(query, lines) { return gap }
        if query.contains("percent") || query.contains("%") { return percentage(query, lines) }
        if query.contains("time") || query.contains("when") {
            if let time = businessHours(query, lines) { return time }
        }
        guard query.hasPrefix("which ") else { return nil }
        return deliveredPrice(query, lines) ?? bundlePrice(query, lines)
    }

    private static let intervalQuestion = regex(#"^how many minutes(?: (?:are (?:available|free|there)|of free time))? between (?:the )?([\p{L} -]{1,48}?) and (?:the )?([\p{L} -]{1,48}?)\??(?: (?:(?:reply|return|give|answer)(?: with)? )?(?:only|just) (?:a |the )?number)?[.!]?$"#)
    private static let intervalRow = regex(#"^([\p{L} -]{1,48}?):? +(\d{1,2}):(\d{2}) *(?:to|[-–—]) *(\d{1,2}):(\d{2})$"#)

    /// Restrict arithmetic to a complete two-event agenda for a single day.
    /// Unknown time zones, extra appointments and overlaps need interpretation.
    private static func intervalGap(_ query: String, _ lines: [String]) -> String? {
        guard lines.count == 2, let names = groups(intervalQuestion, query), names[0] != names[1] else { return nil }
        var times = [String: (Int, Int)]()
        for row in lines {
            guard let m = groups(intervalRow, row.lowercased()), names.contains(m[0]),
                  let a = Int(m[1]), let b = Int(m[2]), let c = Int(m[3]), let d = Int(m[4]),
                  a < 24, b < 60, c < 24, d < 60, a * 60 + b < c * 60 + d else { return nil }
            times[m[0]] = (a * 60 + b, c * 60 + d)
        }
        guard let one = times[names[0]], let two = times[names[1]] else { return nil }
        let difference = max(one.0, two.0) - min(one.1, two.1)
        guard difference >= 0 else { return nil }
        return String(difference) + (query.contains("number") ? "" : (difference == 1 ? " minute" : " minutes"))
    }

    private static let quantityQuestion = regex(#"^which (?:[a-z]+ ){1,4}is (?:the )?(?:cheapest|least expensive) for ([a-z]+|[0-9]{1,4}) ([a-z]+)\?(?: (?:(?:give|answer|reply|return)(?: with)? )?(?:just|only) (?:its|the) name[.!]?)?$"#)
    private static let rateRow = regex(#"^([\p{L} -]{1,40}?) (?:costs? )?([$£€]?)(\d{1,7}(?:\.\d{1,2})?) (?:per ([a-z]+)|for (?:a )?(?:pack|bundle) of ([a-z]+|\d{1,4})(?: ([a-z]+))?)$"#)

    /// Compare whole packs, not advertised prices. A period rate without
    /// a duration is a lower bound only. It cannot win this comparison.
    private static func bundlePrice(_ query: String, _ lines: [String]) -> String? {
        func count(_ text: String) -> Int? {
            if let n = Int(text), (1...9999).contains(n) { return n }
            return ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                    "eleven", "twelve"].firstIndex(of: text.lowercased()).map { $0 + 1 }
        }
        guard (2...32).contains(lines.count), let q = groups(quantityQuestion, query),
              let quantity = count(q[0]), q[1].count >= 3 else { return nil }
        let unit = q[1].hasSuffix("s") ? String(q[1].dropLast()) : q[1]
        var names = Set<String>(), currencies = Set<String>(), floors = [Decimal]()
        var prices = [(Decimal, String)]()
        for line in lines {
            guard let f = groups(rateRow, line), SkyDipInput.safeLabel(f[0]),
                  names.insert(f[0].lowercased()).inserted,
                  let rate = Decimal(string: f[2], locale: Locale(identifier: "en_US_POSIX")) else { return nil }
            currencies.insert(f[1])
            if let size = count(f[4]) {
                guard f[5].isEmpty || [unit, unit + "s"].contains(f[5].lowercased()) else { return nil }
                prices.append((rate * Decimal((quantity + size - 1) / size), f[0]))
            } else if f[3].lowercased() == unit { prices.append((rate * Decimal(quantity), f[0])) }
            else if ["day", "week", "month", "year"].contains(f[3].lowercased()) { floors.append(rate) }
            else { return nil }
        }
        guard currencies.count == 1, prices.count >= 2 else { return nil }
        prices.sort { $0.0 < $1.0 }
        guard prices[0].0 < prices[1].0, floors.allSatisfy({ $0 > prices[0].0 }) else { return nil }
        return prices[0].1
    }

    private static let shareQuestion = regex(#"^what (?:percentage|percent|%)(?: of (?:the |these )?[a-z]+)? (?:is|are) ([a-z]+(?: [a-z]+)?)\??(?: (?:give|return|reply|answer|report)(?: with)? (?:just|only) (?:the )?number)?[.!]?$"#)
    private static let countRow = regex(#"^([a-z]+(?: [a-z]+)?)\s*:\s*([0-9]{1,9})$"#)

    /// A sum of arbitrary counts is not a denominator. Restrict exact
    /// calculation to a stated total or a known, complete status partition.
    private static func percentage(_ query: String, _ lines: [String]) -> String? {
        guard let request = groups(shareQuestion, query)?.first, (2...6).contains(lines.count) else { return nil }
        func key(_ text: String) -> String {
            switch text {
            case "completed", "finished", "done": return "complete"
            default: return text
            }
        }
        var counts = [String: Int]()
        for (i, line) in lines.enumerated() {
            let row = line.lowercased().trimmingCharacters(in: .whitespaces)
            if i == 0, let last = row.split(separator: " ").last, ["summary", "status", "progress", "overview", "breakdown"].contains(last),
               row.count < 60, row.allSatisfy({ $0.isLetter || $0 == " " }) { continue }
            guard let match = groups(countRow, row), let n = Int(match[1]),
                  counts.updateValue(n, forKey: key(match[0])) == nil else { return nil }
        }
        let total = counts.removeValue(forKey: "total")
        guard let n = counts[key(request)] else { return nil }
        let partitions: [Set<String>] = [["complete", "in progress", "not started"], ["complete", "incomplete"],
            ["complete", "remaining"], ["open", "closed"], ["passed", "failed"], ["yes", "no"], ["present", "absent"]]
        let sum = counts.values.reduce(0, +)
        guard (total != nil && counts.count == 1) ||
                (partitions.contains(Set(counts.keys)) && (total == nil || sum == total)) else { return nil }
        let denominator = total ?? sum
        // Keep rounding decisions with the user/model when the exact result
        // needs more than two decimal places.
        guard denominator > 0, n <= denominator, n * 10_000 % denominator == 0 else { return nil }
        let value = Decimal(n) * 100 / Decimal(denominator)
        return NSDecimalNumber(decimal: value).stringValue + (query.contains("number") ? "" : "%")
    }

    private static let week = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    private static let hoursRow = regex(#"^([a-z]+)s?[:.]?\s+(\d{1,2}):(\d{2})\s*(?:[–—-]|to)\s*(\d{1,2}):(\d{2})$"#)
    private static let timeQuestion = regex(#"^(?:when|what time) (?:does|do|will) (?:it|they|the [a-z]+) (open|close) (?:on )?([a-z]+)[?.!]?$"#)
    private static let timeRequest = regex(#"^(?:reply|return|give me|report|answer|tell me)(?: with)?(?: only| just)?(?: with)?(?: the)? ([a-z]+) (opening|closing) time(?: in hh:mm)?[.!]?$"#)

    private static func businessHours(_ query: String, _ lines: [String]) -> String? {
        let request = query.components(separatedBy: ". ").last ?? query
        let day: String, opening: Bool
        if let fields = groups(timeQuestion, request) {
            opening = fields[0] == "open"
            day = fields[1]
        } else if let fields = groups(timeRequest, request) {
            opening = fields[1] == "opening"
            day = fields[0]
        } else { return nil }
        guard let weekday = week.first(where: { $0 == day || $0.prefix(3) == day }) else { return nil }
        let keys: Set<String> = [weekday, weekday + "s", String(weekday.prefix(3))]
        var result: String?
        for line in lines {
            let row = line.lowercased().trimmingCharacters(in: .whitespaces)
            guard row.split(whereSeparator: { !$0.isLetter }).contains(where: { keys.contains(String($0)) }) else { continue }
            guard result == nil, let fields = groups(hoursRow, row), keys.contains(fields[0]),
                  let start = Int(fields[1]), let from = Int(fields[2]),
                  let end = Int(fields[3]), let to = Int(fields[4]),
                  (0...23).contains(start), (0...23).contains(end), (0...59).contains(from), (0...59).contains(to),
                  start * 60 + from < end * 60 + to else { return nil }
            result = String(format: "%02d:%02d", opening ? start : end, opening ? from : to)
        }
        return result
    }

    private static let priceQuestion = regex(#"^which (available |in stock )?(?:[a-z]+ )?is (cheapest|least expensive|most expensive|priciest) (?:including|with) (shipping|delivery|postage)\?(?:(?: reply| give me| return| answer)(?: with)? (?:just|only)(?: with)? (?:the|its) name[.!]?)?$"#)
    private static let priceRow = regex(#"^([\p{L}][\p{L} -]{0,46}?)\s+(?:costs? )?([$€£]?)([0-9]{1,8}(?:\.[0-9]{1,2})?)\s*(?:plus|\+)\s*([$€£]?)([0-9]{1,8}(?:\.[0-9]{1,2})?) (shipping|delivery|postage)(?:,? (in stock|available|unavailable|out of stock|sold out))?$"#)

    private static func deliveredPrice(_ query: String, _ lines: [String]) -> String? {
        guard lines.count >= 2, let request = groups(priceQuestion, query) else { return nil }
        let low = ["cheapest", "least expensive"].contains(request[1])
        let locale = Locale(identifier: "en_US_POSIX")
        var names = Set<String>(), units = Set<String>()
        var totals = [(Decimal, String)]()
        for line in lines {
            guard let fields = groups(priceRow, line.trimmingCharacters(in: .whitespaces)),
                  fields[1] == fields[3], fields[5].lowercased() == request[2],
                  names.insert(fields[0].lowercased()).inserted, SkyDipInput.safeLabel(fields[0]),
                  let item = Decimal(string: fields[2], locale: locale),
                  let fee = Decimal(string: fields[4], locale: locale) else { return nil }
            units.insert(fields[1])
            if !request[0].isEmpty {
                guard !fields[6].isEmpty else { return nil }
                if !["available", "in stock"].contains(fields[6].lowercased()) { continue }
            }
            totals.append((item + fee, fields[0]))
        }
        guard units.count == 1, totals.count >= 2 else { return nil }
        totals.sort { low ? $0.0 < $1.0 : $0.0 > $1.0 }
        return totals[0].0 == totals[1].0 ? nil : totals[0].1
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // Only compile static patterns. The caller bounds every input.
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func groups(_ expression: NSRegularExpression, _ value: String) -> [String]? {
        let range = NSRange(value.startIndex..., in: value)
        guard let match = expression.firstMatch(in: value, range: range), match.range == range else { return nil }
        return (1..<match.numberOfRanges).map { i in
            guard let stringRange = Range(match.range(at: i), in: value) else { return "" }
            return String(value[stringRange])
        }
    }
}
