import Foundation

/// Deliberately narrow syntax for actions with multiple effects. A model can't expand the scope.
public enum SkyDipWorkflow: Equatable, Sendable {
    case tabs(count: Int, goal: String)
    case seek(down: Bool, label: String)
    case selections(String)
    case remember
    case forget

    public static func parse(_ raw: String) -> Self? {
        let sentence = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
        let text = sentence.lowercased()
        guard !text.contains("?"), !text.contains("\n"), !text.contains(";"),
              !text.contains("actually"), !text.contains("don't"), !text.contains("do not") else { return nil }
        if ["remember selection", "remember this selection", "remember selected text"].contains(text) { return .remember }
        if ["forget selections", "clear selections", "forget selected text"].contains(text) { return .forget }
        for prefix in ["compare selections", "compare these selections", "summarize selections",
                       "summarize these selections", "use selections", "use my selections"] {
            if text == prefix || text.hasPrefix(prefix + " ") || text.hasPrefix(prefix + ",") {
                return .selections(sentence)
            }
        }
        for direction in ["up", "down"] {
            let prefix = "scroll \(direction) until "
            if text.hasPrefix(prefix) {
                let label = String(sentence.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                guard !label.isEmpty, label.count <= 96, !label.contains(","), !text.contains(" then ") else { return nil }
                return .seek(down: direction == "down", label: label)
            }
        }
        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count >= 4, ["compare", "summarize", "summarise"].contains(words[0]),
              ["these", "the"].contains(words[1]) else { return nil }
        let counts: [Substring: Int] = ["two":2, "three":3, "four":4, "five":5, "2":2, "3":3, "4":4, "5":5]
        guard let n = counts[words[2]], words[3] == "tabs" || words[3] == "tabs," else { return nil }
        return .tabs(count: n, goal: sentence)
    }
}

public struct SkyDipSources: Sendable {
    public private(set) var entries: [String] = []
    private var seen = Set<String>()
    private var originals = Set<Int>()
    public init() {}

    /// Comparisons are display-only. Never decode an action from either field.
    public static func comparisonAnswer(_ response: String) throws -> String {
        let data = Data(response.utf8)
        guard data.count <= 8192,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys) == ["facts", "answer"],
              object["facts"] is [Any] || object["facts"] is String,
              let answer = object["answer"] as? String, answer.count <= 3000,
              !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw SkyDipBlock.invalid }
        return answer
    }

    /// Keep each source identifiable even if several pages contain the same terms.
    /// The payload limit accounts for the prompt and UTF-8 expansion at the service boundary.
    public mutating func add(name: String, content: String, limit: Int = 1350) throws {
        let value = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !name.isEmpty else { throw SkyDipBlock.ambiguous }
        guard entries.count < 5 else { throw SkyDipBlock.limit }
        var clipped = ""
        for character in value {
            if clipped.utf8.count + character.utf8.count > limit { break }
            clipped.append(character)
        }
        guard !clipped.isEmpty else { throw SkyDipBlock.limit }
        // Changing a byte limit must not turn a duplicate into a second source.
        // Keep only a process-local fingerprint of the full, unretained excerpt.
        var identity = Hasher()
        identity.combine(name.prefix(100))
        identity.combine(value)
        let original = identity.finalize()
        guard !originals.contains(original),
              seen.insert("\(name.prefix(100))\n\(clipped)").inserted else { throw SkyDipBlock.stalled }
        originals.insert(original)
        entries.append("[\(entries.count+1)] \(name.prefix(100))\n\(clipped)" + (clipped == value ? "" : " [truncated]"))
    }
}
