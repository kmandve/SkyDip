import Foundation

/// The Mail item id is scoped to this in-memory inbox snapshot. Position
/// disambiguates repeated rows and is never used as proof of message identity.
public struct SkyDipEnvelope: Hashable, Sendable, Identifiable {
    public let id: Int
    public let sender: String
    public let subject: String
    public let position: Int

    public init(id: Int, sender: String, subject: String, position: Int) {
        self.id = id
        self.sender = sender
        self.subject = subject
        self.position = position
    }
}

public enum SkyDipMail {
    private static func folded(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                  locale: Locale(identifier: "en_US_POSIX")).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Only a user gesture in the Mail tab loads messages. A spoken search
    /// merely opens that tab and fills in a filter.
    public static func search(_ raw: String) -> String? {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.count <= 250, !line.contains("?"), !line.contains("\n"), !line.contains(";") else { return nil }
        let text = line.lowercased().trimmingCharacters(in: .punctuationCharacters)
        for verb in ["search ", "find ", "show ", "look through "] {
            for noun in ["my emails", "my mail", "emails", "mail", "my inbox", "inbox", "email"] {
                let prefix = verb + noun
                if text == prefix { return "" }
                guard text.hasPrefix(prefix + " ") else { continue }
                var query = String(line.dropFirst(prefix.count + 1)).trimmingCharacters(in: CharacterSet(charactersIn: ".! "))
                if query.lowercased().hasPrefix("for ") { query.removeFirst(4) }
                return query
            }
        }
        return nil
    }

    public static func filter(_ headers: [SkyDipEnvelope], query: String) -> [SkyDipEnvelope] {
        let text = folded(query)
        guard !text.isEmpty else { return headers }
        var sender = "", subject = "", any = ""
        if text.hasPrefix("from ") || text.hasPrefix("from:") {
            let parts = text.dropFirst(5).components(separatedBy: " about ")
            sender = parts[0].trimmingCharacters(in: .whitespaces)
            subject = parts.dropFirst().joined(separator: " about ")
        } else if text.hasPrefix("about ") { subject = String(text.dropFirst(6)) }
        else if text.hasPrefix("subject:") { subject = String(text.dropFirst(8)).trimmingCharacters(in: .whitespaces) }
        else { any = text }
        func has(_ words: String, in field: String) -> Bool {
            words.split(separator: " ").allSatisfy { field.contains($0) }
        }
        return headers.filter { header in
            let from = folded(header.sender), title = folded(header.subject)
            return has(sender, in: from) && has(subject, in: title) && has(any, in: from + " " + title)
        }
    }
}

/// Imported mail is untrusted. No remote images or link previews. Always
/// disclose the real host and full destination before handing off to macOS.
public struct SkyDipMailLink: Hashable, Sendable {
    public let label: String
    public let url: URL
    public let host: String

    public init?(label: String, raw: String) {
        guard raw.utf8.count <= 4096, raw.lowercased().hasPrefix("https://"),
              !raw.contains("\\"), raw.unicodeScalars.allSatisfy({ $0.value > 32 && $0.value < 127 }),
              let parts = URLComponents(string: raw), parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443, let url = parts.url, let host = url.host?.lowercased(),
              host.count <= 253, !host.hasSuffix(".local"), !host.hasSuffix(".localhost"),
              !host.hasSuffix(".internal"), !host.hasSuffix(".home.arpa"),
              host.contains("."), let suffix = host.split(separator: ".").last,
              suffix.count >= 2, suffix.allSatisfy({ $0.isLetter }),
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ part in
                  !part.isEmpty && part.count <= 63 && !part.hasPrefix("xn--") &&
                  !part.hasPrefix("-") && !part.hasSuffix("-") &&
                  part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }), let decoded = raw.removingPercentEncoding,
              decoded.rangeOfCharacter(from: .controlCharacters) == nil,
              url.pathComponents.dropFirst().allSatisfy(SkyDipInput.safeLabel) else { return nil }
        let name = label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        self.label = String((name.isEmpty ? host : name).prefix(100))
        self.url = url
        self.host = host
    }

    public static func visible(in text: String) -> [Self] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        var seen = Set<String>()
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).prefix(64).compactMap {
            guard let range = Range($0.range, in: text) else { return nil }
            let raw = String(text[range])
            guard seen.insert(raw).inserted else { return nil }
            return SkyDipMailLink(label: "", raw: raw)
        }
    }
}
