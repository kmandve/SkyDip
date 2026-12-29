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
        if query.contains("time") || query.contains("when") {
            if let time = businessHours(query, lines) { return time }
        }
        guard query.hasPrefix("which ") else { return nil }
        return deliveredPrice(query, lines)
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
