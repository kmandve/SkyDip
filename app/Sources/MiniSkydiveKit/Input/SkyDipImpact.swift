import Foundation

/// Ordinary controls may use direct mode. These labels and their hidden
/// aliases must not be reachable through an ordinary click, gesture or tap.
public enum SkyDipImpact: String, Sendable {
    case destructive, external, purchase, settings, change

    private static let classes: [(Self, Set<Substring>)] = [
        (.destructive, ["delete", "deleting", "destroy", "remove", "erase", "purge", "wipe", "trash", "discard",
                        "empty", "uninstall", "reset", "clear", "revoke", "deactivate", "terminate", "expunge",
                        "overwrite", "format", "revert", "shred", "drop", "destroy", "unsubscribe"]),
        (.purchase, ["purchase", "pay", "buy", "order", "subscribe", "checkout", "bid", "donate", "transfer",
                     "renew", "refund", "deposit", "withdraw", "upgrade", "book", "reserve", "charge"]),
        (.external, ["share", "send", "submit", "publish", "post", "forward", "reply", "invite", "upload",
                     "deploy", "resend", "emailing", "broadcast", "commit", "merge", "release", "announce"]),
        (.settings, ["allow", "trust", "approve", "grant", "accept", "authorize", "connect", "disconnect",
                     "install", "join", "leave", "enroll", "sync", "unblock", "block", "disable", "enable"]),
        (.change, ["save", "confirm", "replace", "archive", "import", "export", "download", "apply",
                   "rename", "duplicate", "quit", "close", "update", "unpublish"])
    ]

    static func normalized(_ text: String) -> String {
        let plain = text.folding(options: [.widthInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var expanded = ""
        for ch in plain {
            if ch.isUppercase && expanded.last?.isLowercase == true { expanded.append(" ") }
            expanded.append(ch)
        }
        return expanded.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    public static func classify(_ label: String) -> Self? {
        guard !label.isEmpty else { return nil }
        let value = normalized(label)
        return classifyNormalized(value)
    }

    static func classifyNormalized(_ value: String) -> Self? {
        let words = value.split(separator: " ")
        if words.first == "order", value.range(of: #"^order (?:[a-z]{1,8} )?[0-9]{3,14}$"#,
                                                options: .regularExpression) != nil { return nil }
        if value.contains("move to bin") || value.contains("move to the bin") { return .destructive }
        if value.contains("check out") || value.contains("place bid") { return .purchase }
        if value.contains("sign out") || value.contains("log out") || value.contains("change account") { return .settings }
        for (kind, terms) in classes where words.contains(where: terms.contains) { return kind }
        return nil
    }

    /// Even in a review, no credentials, security dialogs, command execution,
    /// custom schemes or entry of financial information.
    public static func reviewable(_ label: String) -> Bool {
        guard !label.isEmpty, label.utf8.count <= 480,
              label.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil,
              !label.contains("://"), !label.contains("/"), !label.contains(";") else { return false }
        let words = normalized(label)
        let forbidden: Set<Substring> = ["password", "passkey", "token", "otp", "credential", "credentials", "pin",
            "code", "card", "wallet", "bank", "payment", "billing", "security", "login", "signin", "verification",
            "terminal", "shell", "script", "javascript", "admin", "run", "execute", "command", "sudo", "installer"]
        let flat = words.replacingOccurrences(of: " ", with: "")
        return words.split(separator: " ").allSatisfy { !forbidden.contains($0) } &&
            !["signin", "password", "passcode", "privatekey", "apikey", "creditcard", "twofactor",
              "accesskey", "onetimecode"].contains(where: flat.contains)
    }
}
