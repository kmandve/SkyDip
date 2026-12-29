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
        } else if let fixed = SkyDipSpeech.suggestedTab(for: first),
                  Self.singleTab(rhs, matching: fixed) {
            self = .route(b)
        } else if let fixed = SkyDipSpeech.suggestedTab(for: second),
                  Self.singleTab(lhs, matching: fixed) {
            self = .route(a)
        } else { self = .repeatRequest }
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
