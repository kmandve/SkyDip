import Foundation
import MiniSkydiveKit

/// Stop on a partial safety command. Never dispatch a new command on top of
/// an old one. A correction or resume is applied only after finalization.
enum VoiceInterruption: Equatable {
    case stop, privacy, hold, correction, resume, background

    static func detect(_ text: String, final: Bool) -> Self {
        var words = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
        for prefix in ["hey skydip ", "hey sky dip ", "skydip ", "sky dip ", "please "] {
            if words.hasPrefix(prefix) || words.hasPrefix(String(prefix.dropLast()) + ",") {
                words = String(words.dropFirst(prefix.count).drop(while: { $0.isWhitespace || $0 == "," }))
                break
            }
        }
        switch words {
        case "stop", "stop now", "stop please", "stop that", "stop task", "stop the task",
             "cancel", "cancel that", "cancel task", "cancel the task", "never mind", "nevermind": return .stop
        case "privacy pause", "pause", "pause listening": return .privacy
        case "wait", "wait a minute", "wait a second", "wait a sec", "hold on", "hang on",
             "pause task", "pause the task", "no wait", "no, wait": return .hold
        default: break
        }
        if ["continue task", "resume task"].contains(where: { words == $0 || words.hasPrefix($0 + " ") }) {
            return .resume
        }
        if let replacement = SkyDipIntent.replacement(in: words), SkyDipIntent.startsAction(replacement) {
            return .correction
        }
        guard final else { return .background }
        if words.hasPrefix("wait,") || words.hasPrefix("no wait,") { return .hold }
        let speech = SkyDipIntent.canonical(words)
        if case .blocked = SkyDipCommand.parse(speech) { return .background }
        return SkyDipIntent.startsAction(speech) || SkyDipCommand.parse(speech) != nil ? .hold : .background
    }
}
