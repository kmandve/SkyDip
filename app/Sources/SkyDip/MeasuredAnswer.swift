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
        if let value = listAnswer(query, lines) { return value }
        if query.contains("minutes"), let gap = intervalGap(query, lines) { return gap }
        if query.contains("percent") || query.contains("%") { return percentage(query, lines) }
        if query.contains("time") || query.contains("when") {
            if let time = businessHours(query, lines) { return time }
        }
        if query.hasPrefix("how many ") { return shortage(query, lines) ?? netCount(query, lines) }
        if query.contains(" after ") || query.contains(" before ") {
            if let time = availableTime(query, lines) { return time }
        }
        guard query.hasPrefix("which ") else { return nil }
        if query.contains(" per "), let result = unitRate(query, lines) { return result }
        return deliveredPrice(query, lines) ?? bundlePrice(query, lines)
    }

    private static let rateQuestion = regex(#"^which [a-z]+ (uses|has|costs|weighs) (?:the )?(least|lowest|less|lower|most|highest|more|higher)(?: ([a-z]+))? per ([a-z]{2,24})\??(?: (?:(?:give|return|reply with) )?(?:(?:just|only) (?:the )?(?:id|name|code)|(?:id|name|code) only)[.!]?)?$"#)
    private static let ratioRow = regex(#"^([\p{L}][\p{L}0-9_-]{0,30}):? +([$€£]?)([0-9]{1,8}(?:\.[0-9]{1,4})?) *(mg|g|kg|mL|L|Wh|kWh|min|h)? +(?:for|over) +([0-9]{1,8}) +([a-z]{2,25})$"#)
    // Compare by cross-multiplication. No binary floats, currency mixing,
    // averaging unrelated quantities, or rounding of close contenders.
    private static func unitRate(_ question: String, _ rows: [String]) -> String? {
        guard (2...48).contains(rows.count), let q = groups(rateQuestion, question) else { return nil }
        let small = ["least", "less", "lowest", "lower"].contains(q[1])
        let allowed: Set<String>
        switch q[2].isEmpty ? q[0] : q[2] {
        case "costs", "cost", "price", "money": allowed = ["$", "£", "€"]
        case "weight", "mass", "weighs", "packaging": allowed = ["mass"]
        case "volume", "water", "fuel": allowed = ["volume"]
        case "energy", "electricity": allowed = ["energy"]
        case "time": allowed = ["time"]
        default: return nil
        }
        let scales: [String: (String, Int)] = [
            "mg": ("mass", 1), "g": ("mass", 1000), "kg": ("mass", 1_000_000),
            "ml": ("volume", 1), "l": ("volume", 1000), "wh": ("energy", 1), "kwh": ("energy", 1000),
            "min": ("time", 1), "h": ("time", 60)
        ]
        var seen = Set<String>(), units = Set<String>(), tied = false
        var best: (amount: Decimal, count: Decimal, name: String)?
        for row in rows {
            guard let f = groups(ratioRow, row), seen.insert(f[0].lowercased()).inserted,
                  SkyDipInput.safeLabel(f[0]), f[1].isEmpty != f[3].isEmpty,
                  [q[3], q[3]+"s"].contains(f[5].lowercased()),
                  let value = Decimal(string: f[2], locale: Locale(identifier: "en_US_POSIX")),
                  let count = Int(f[4]), count > 0 else { return nil }
            let scale = scales[f[3].lowercased()] ?? (f[1], 1)
            guard allowed.contains(scale.0) else { return nil }
            units.insert(scale.0)
            let amount = value * Decimal(scale.1)
            if let b = best {
                let left = amount * b.count, right = b.amount * Decimal(count)
                if left == right { tied = true; continue }
                if small ? left > right : left < right { continue }
            }
            best = (amount, Decimal(count), f[0])
            tied = false
        }
        return units.count == 1 && !tied ? best?.name : nil
    }

    private static let shortageQuestion = regex(#"^how many (?:more ([a-z]+) (?:are needed|do (?:we|i) need)|([a-z]+) are (?:missing|short)) for ([0-9]{1,6}) (?:full )?([a-z]{2,25})\??(?: (?:(?:just|only) (?:the )?number|number only)[.!]?)?$"#)
    private static let stockRow = regex(#"^([a-z]+(?: [a-z]+){0,3}):? +([0-9]{1,8})$"#)
    private static func shortage(_ query: String, _ rows: [String]) -> String? {
        guard (2...24).contains(rows.count), let q = groups(shortageQuestion, query),
              let size = Int(q[2]), size > 0 else { return nil }
        let item = q[0].isEmpty ? q[1] : q[0]
        let unit = q[3].hasSuffix("xes") ? String(q[3].dropLast(2)) :
            q[3].hasSuffix("s") ? String(q[3].dropLast()) : q[3]
        var per: Int?, available: Int?
        for row in rows {
            guard let f = groups(stockRow, row.lowercased()), let value = Int(f[1]) else { return nil }
            if f[0] == "\(item) per \(unit)" {
                guard per == nil, value > 0 else { return nil }
                per = value
            } else if ["in stock", "stock", "available", "\(item) available", "\(item) in stock",
                       "stock of \(item)", "\(item) on hand"].contains(f[0]) {
                guard available == nil else { return nil }
                available = value
            } else {
                // Ignore only separate, plainly labelled inventory items.
                guard row.contains(":"), !f[0].contains(" "), f[0].hasSuffix("s"),
                      ![item, q[3], "returns", "losses", "reserves", "defects", "shortages",
                        "backorders", "orders", "extras", "damages", "holds"].contains(f[0]) else { return nil }
            }
        }
        guard let per, let available else { return nil }
        return String(max(0, size * per - available))
    }

    private static let countQuestion = regex(#"^how many (?:completed |recorded |collected |total )?([a-z]{2,30}) (?:remain|are left|are there) (?:(?:after )?excluding |after removing |after )([a-z]+(?: [a-z]+)?)(?: are (?:excluded|removed))?\??(?: (?:(?:only|just) (?:the )?number|number only)[.!]?)?$"#)
    private static let numberedItems = regex(#"^(recorded|collected|total|planned|target) ([0-9]{1,8}) ([a-z]+)$"#)
    private static func netCount(_ query: String, _ rows: [String]) -> String? {
        guard (2...4).contains(rows.count), let q = groups(countQuestion, query) else { return nil }
        let item = q[0], exclusion = q[1]
        guard !["planned", "recorded", "total", "target", "collected"].contains(exclusion),
              !exclusion.contains(" ") || exclusion.hasSuffix(" " + item),
              !query.contains(" after ") || query.contains("excluding ") || query.contains("removing ") ||
              query.contains(" are excluded") || query.contains(" are removed") else { return nil }
        var total: Int?, remove: Int?
        for row in rows.map({ $0.lowercased() }) {
            let key: String, value: Int
            if let f = groups(numberedItems, row), f[2] == item, let amount = Int(f[1]) {
                key = f[0] + " " + item
                value = amount
            } else if let f = groups(stockRow, row), let amount = Int(f[1]) {
                key = f[0]
                value = amount
            } else { return nil }
            if ["total ", "collected ", "recorded "].contains(where: { key == $0 + item }) {
                guard total == nil else { return nil }
                total = value
            } else if key == exclusion || key == exclusion + " " + item {
                guard remove == nil else { return nil }
                remove = value
            } else if key != "planned " + item && key != "target " + item { return nil }
        }
        guard let total, let remove, total >= remove else { return nil }
        return String(total - remove)
    }

    private static let slotQuestion = regex(#"^(?:when is|what is|what's|show me|find) (?:the )?(first|next|earliest|last|latest) (?:open|available|free) (?:slot|appointment|time|opening) (after|before) (?:the )?([a-z]+(?: [a-z]+){0,3}|[0-9]{1,2}:[0-9]{2})\??(?: (?:(?:only|just) (?:the )?time|time only)[.!]?)?$"#)
    private static let slotRow = regex(#"^([0-9]{1,2}):([0-9]{2}) +(free|open|available|taken|reserved|full|booked|busy|unavailable|closed)$"#)
    private static let clockRow = regex(#"^([a-z]+(?: [a-z]+){0,3}) +([0-9]{1,2}):([0-9]{2})$"#)
    /// Only explicit slots count. A gap in a calendar alone never establishes
    /// availability. Exclude ties with conflicting status and busy intervals.
    private static func availableTime(_ query: String, _ rows: [String]) -> String? {
        guard let q = groups(slotQuestion, query) else { return nil }
        let after = q[1] == "after"
        guard q[0] != "next" || after else { return nil }
        func minute(_ hour: String, _ part: String) -> Int? {
            guard let h = Int(hour), let m = Int(part), (0..<24).contains(h), (0..<60).contains(m) else { return nil }
            return h * 60 + m
        }
        var limit: Int?, times = [Int: Bool](), busy = [Range<Int>]()
        if q[2].contains(":") {
            let clock = q[2].components(separatedBy: ":")
            guard let value = minute(clock[0], clock[1]) else { return nil }
            limit = value
        }
        for row in rows.map({ $0.lowercased() }) {
            if let event = groups(intervalRow, row) {
                guard let start = minute(event[1], event[2]), let end = minute(event[3], event[4]),
                      end > start else { return nil }
                let name = event[0].trimmingCharacters(in: .whitespaces)
                if name == q[2] {
                    guard limit == nil else { return nil }
                    limit = after ? end : start
                } else { busy.append(start..<end) }
            } else if let f = groups(slotRow, row), let t = minute(f[0], f[1]) {
                let free = ["free", "open", "available"].contains(f[2])
                if let old = times.updateValue(free, forKey: t), old != free { return nil }
            } else {
                guard let f = groups(clockRow, row), f[0] != q[2],
                      ["morning", "afternoon", "evening", "start", "open"].contains(f[0]),
                      minute(f[1], f[2]) != nil else { return nil }
            }
        }
        guard let limit else { return nil }
        let options = times.compactMap { time, free in free && (after ? time > limit : time < limit) ? time : nil }
        guard let value = ["latest", "last"].contains(q[0]) ? options.max() : options.min(),
              !busy.contains(where: { $0.contains(value) }) else { return nil }
        return String(format: "%02d:%02d", value / 60, value % 60)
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
