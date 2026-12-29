import Foundation

/// Transfers a reviewed answer, never a command or a clipboard event. The
/// user's committed words supply the whole destination and the final verb.
public enum SkyDipResultTransfer {
    private static let references = ["that", "it", "the answer", "your answer", "that answer",
                                     "the result", "the summary", "the text", "the draft", "your response"]
    private static let destinations = ["put", "insert", "copy", "paste", "write", "add"]

    public static func draft(_ report: String) -> SkyDipCommand? {
        // Use only text. A hard line break could submit a form.
        let text = report.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        guard SkyDipCommand.validDraft(text),
              !text.unicodeScalars.contains(where: { $0.properties.isBidiControl }) else { return nil }
        return .draft(text)
    }

    static func destination(_ raw: String) -> String? {
        let value = raw.lowercased()
        guard let verb = value.split(separator: " ").first, destinations.contains(String(verb)) else { return nil }
        for reference in references {
            let phrase = "\(verb) \(reference) "
            guard value.hasPrefix(phrase) else { continue }
            let rest = value.dropFirst(phrase.count)
            for join in ["in ", "into ", "to "] where rest.hasPrefix(join) {
                return SkyDipApplications.resolve(String(rest.dropFirst(join.count)))
            }
        }
        return nil
    }

    /// Recognize the explicit final clause from the right, so a conjunction
    /// in the source description stays in the user's original request.
    static func plan(_ text: String, sourceApp: (String) -> (id: String, rest: String)?) -> [SkyDipStep]? {
        if let app = destination(text) { return [.switchTo(app), .insertResult] }
        var body = text
        var destinationID: String?
        for join in [" then ", " and "] {
            guard let cut = body.range(of: join, options: [.caseInsensitive, .backwards]) else { continue }
            let last = String(body[cut.upperBound...])
            var head = String(body[..<cut.lowerBound])
            if let app = destination(last) {
                destinationID = app
            } else if references.contains(where: { last.lowercased() == "type " + $0 || last.lowercased() == "insert " + $0 }),
                      let launch = head.range(of: " then ", options: [.caseInsensitive, .backwards]),
                      case .openApp(let app) = SkyDipCommand.parse(String(head[launch.upperBound...])) {
                destinationID = app
                head = String(head[..<launch.lowerBound])
            } else { continue }
            body = head.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
            if body.lowercased().hasSuffix(" and") { body.removeLast(4) }
            break
        }
        guard let target = destinationID else { return nil }
        var steps = [SkyDipStep]()
        if let source = sourceApp(body) {
            steps.append(.switchTo(source.id))
            body = source.rest
        }
        let lower = body.lowercased()
        guard !lower.contains(" then "), !lower.contains(" if "),
              ["summarize ", "summarise ", "read ", "describe ", "explain ", "extract ", "draft ", "rewrite ",
               "translate ", "tell me ", "list ", "outline ", "compare "].contains(where: lower.hasPrefix) else { return nil }
        steps += [.consult(body), .switchTo(target), .insertResult]
        return steps
    }
}
