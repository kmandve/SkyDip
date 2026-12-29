import Foundation
import MiniSkydiveKit

/// Select one utterance, never splice an action from one recognizer onto
/// the target from another. A selected utterance goes through Desk.run,
/// including all target, payload, permission and physical-review checks.
enum WhisperRouting: Equatable {
    case route(String), repeatRequest, stop, privacy

    @MainActor init(_ pair: SkyDipSpeechChoice, nicknames: [AppNickname] = []) {
        let a = pair.apple
        let b = pair.second ?? ""
        let safety = [a, b].map { VoiceInterruption.detect($0, final: true) }
        if safety.contains(.privacy) { self = .privacy; return }
        if safety.contains(.stop) { self = .stop; return }
        guard !a.isEmpty || !b.isEmpty else { self = .repeatRequest; return }
        // A held request is intentional. A verifier outage, long utterance or
        // memory pressure must not turn it into a required editing session.
        if a.isEmpty || b.isEmpty || pair.agree {
            self = .route(a.isEmpty ? b : a)
            return
        }
        let first = AppNickname.canonical(a, in: nicknames)
        let second = AppNickname.canonical(b, in: nicknames)
        if let winner = pair.navigationWinner {
            self = .route(winner)
            return
        }
        let lhs = SkyDipCommand.parse(first), rhs = SkyDipCommand.parse(second)
        // Never normalize quoted, literal or structured payloads. The writing
        // review keeps the original character sequence visible and editable.
        if Self.literal(first) || Self.literal(second) {
            if case .draft(let x) = lhs, case .draft(let y) = rhs, x == y { self = .route(a) }
            else { self = .repeatRequest }
            return
        }

        if Self.cosmetic(first) == Self.cosmetic(second) {
            self = .route(a)
            return
        }
        if Self.readQuestion(first), Self.readQuestion(second),
           Self.cosmetic(first).trimmingCharacters(in: CharacterSet(charactersIn: "?")) ==
           Self.cosmetic(second).trimmingCharacters(in: CharacterSet(charactersIn: "?")) {
            self = .route(first.hasSuffix("?") ? a : b)
            return
        }
        // The verifier is better at short word endings in quiet speech.
        // Use that preference only inside a closed, reversible grammar.
        // Never change an arbitrary name, region, amount or literal payload.
        if pair.engine == .qwen {
            if Self.sameSpokenGoal(first, second) {
                self = .route(b)
                return
            }
            if Self.navigation(second, completes: first, as: rhs) {
                self = .route(b)
                return
            }
            if Self.navigation(first, completes: second, as: lhs) {
                self = .route(a)
                return
            }
        }
        guard Self.shortCommand(first), Self.shortCommand(second) else { self = .repeatRequest; return }
        if let command = lhs, command == rhs {
            switch command {
            case .nextTab, .previousTab, .newTab, .openApp, .browserBack, .browserForward, .scroll,
                 .windows, .selectTab, .clearMarks:
                self = .route(a)
                return
            default: break
            }
        }
        // A clipped verb is recoverable if both recognizers independently
        // identified the same app. Never guess which app from a similar name.
        if case .openApp(let id) = lhs, SkyDipApplications.resolve(second) == id {
            self = .route(a)
        } else if case .openApp(let id) = rhs, SkyDipApplications.resolve(first) == id {
            self = .route(b)
        } else if !first.lowercased().hasSuffix(" time"),
                  let fixed = SkyDipSpeech.suggestedTab(for: first),
                  Self.singleTab(rhs, matching: fixed) {
            self = .route(b)
        } else if !second.lowercased().hasSuffix(" time"),
                  let fixed = SkyDipSpeech.suggestedTab(for: second),
                  Self.singleTab(lhs, matching: fixed) {
            self = .route(a)
        } else { self = .repeatRequest }
    }

    /// Ignore speech punctuation between words, or an unstressed article
    /// inside a spoken instruction. Never drop content words, amounts,
    /// qualifiers, ordinals, or elements of a literal label.
    private static func sameSpokenGoal(_ first: String, _ second: String) -> Bool {
        func tokens(_ text: String) -> [Substring]? {
            let plain = text.lowercased().replacingOccurrences(of: ", ", with: " ")
            guard plain.count <= 180, plain.allSatisfy({ $0.isLetter || $0 == " " }) else { return nil }
            let parts = plain.split(separator: " ")
            guard parts.count >= 4, let verb = parts.first,
                  ["find", "compare", "summarize", "read", "explain", "show", "locate", "describe", "highlight"].contains(verb),
                  Set(parts).isDisjoint(with: ["if", "or", "unless", "then", "and", "actually", "not", "no", "never",
                                               "instead", "dont", "click", "press", "open", "select", "save", "delete"])
            else { return nil }
            return parts.filter { $0 != "the" }
        }
        guard let a = tokens(first), let b = tokens(second) else { return false }
        return a == b && a.count >= 3
    }

    /// Recognize disagreement about a clipped function word, not about
    /// which way to move. Demand a verbatim directional anchor in both.
    private static func navigation(_ text: String, completes fragment: String, as command: SkyDipCommand?) -> Bool {
        guard shortCommand(text), shortCommand(fragment) else { return false }
        let whole = text.lowercased().split(separator: " ").map(String.init)
        let part = fragment.lowercased().split(separator: " ").map(String.init)
        guard !part.isEmpty, whole != part else { return false }
        switch command {
        case .nextTab, .previousTab, .windows(.recent):
            guard let end = whole.last, ["tab", "window"].contains(end),
                  whole.dropLast().last.map({ ["previous", "next", "last"].contains($0) }) == true else { return false }
            if whole.count >= 4, whole.first == "switch",
               whole.dropFirst().elementsEqual(part) ||
                (whole.dropFirst().elementsEqual(part.dropFirst()) && part.first == "witch") { return true }
            return whole.dropLast().elementsEqual(part) ||
                (whole.dropLast().elementsEqual(part.dropLast()) && part.last == end + "s")
        case .scroll(let n) where abs(n) == 1:
            guard whole.first == "scroll", whole.count >= 2 else { return false }
            if whole.dropFirst().elementsEqual(part) { return true }
            if whole.count >= 3, part.first == "roll",
               whole.dropFirst().elementsEqual(part.dropFirst()) { return true }
            guard whole.dropLast().elementsEqual(part.dropLast()), let suffix = part.last else { return false }
            // An unrecognized variant of a quantity is safe to disregard
            // only if it is a one-letter substitution in the diminutive.
            guard whole.last == "bit", suffix.count == 3 else { return false }
            return zip(suffix, "bit").filter { $0.0 != $0.1 }.count == 1
        default: return false
        }
    }

    private static func literal(_ text: String) -> Bool {
        let value = text.lowercased()
        return ["dictate ", "type ", "write ", "replace ", "fill ", "insert ", "enter ", "paste ",
                "draft ", "compose ", "send ", "reply "].contains {
            value.hasPrefix($0) || value.contains(" " + $0)
        }
    }

    private static func cosmetic(_ text: String) -> String {
        text.lowercased().split(whereSeparator: { $0 == " " }).joined(separator: " ")
    }

    private static func readQuestion(_ text: String) -> Bool {
        let value = text.lowercased()
        return AnswerRequest.explanation(value) ||
            ["who ", "when ", "why ", "where ", "which ", "what "].contains(where: value.hasPrefix)
    }

    private static func shortCommand(_ text: String) -> Bool {
        guard text.count <= 90, text.allSatisfy({ $0.isLetter || $0 == " " }) else { return false }
        return Set(text.lowercased().split(separator: " ")).isDisjoint(with: [
            "not", "no", "never", "dont", "cannot", "stop", "cancel", "wait", "actually", "instead",
            "if", "unless", "when", "without", "except", "or", "and", "then", "before", "after", "how", "whether"
        ])
    }

    private static func singleTab(_ command: SkyDipCommand?, matching suggestion: String) -> Bool {
        guard let command, command == SkyDipCommand.parse(suggestion) else { return false }
        switch command {
        case .nextTab, .previousTab, .newTab: return true
        default: return false
        }
    }
}
