import Foundation

/// One exact item from an app's own top-level menu. Only committed user
/// language may create this request. No shortcut is inferred from a label.
package struct SkyDipMenuRequest: Equatable, Sendable {
    package let menu: String
    package let label: String

    private static let common = [
        "new note": "file", "new folder": "file", "new document": "file", "new window": "file",
        "new tab group": "file", "print": "file", "save": "file", "save as": "file",
        "undo": "edit", "redo": "edit", "select all": "edit", "zoom in": "view",
        "zoom out": "view", "actual size": "view", "show sidebar": "view", "hide sidebar": "view",
        "enter full screen": "view", "exit full screen": "view", "minimize": "window",
        "show all tabs": "view", "show toolbar": "view", "hide toolbar": "view"
    ]

    private static func name(_ value: String) -> String {
        value.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " …."))
    }

    package static func parse(_ original: String) -> Self? {
        guard original.count <= 180, SkyDipImpact.reviewable(original), !original.contains("?") else { return nil }
        let value = name(original)
        if let menu = common[value] { return Self(menu: menu, label: value) }
        var group: String
        let item: String
        if value.hasPrefix("use the "), let split = value.range(of: " menu to choose ") {
            group = String(value[..<split.lowerBound].dropFirst(8))
            item = String(value[split.upperBound...])
        } else {
            guard let prefix = ["choose ", "click ", "select ", "press "].first(where: value.hasPrefix),
                  let divider = value.range(of: " from ", options: .backwards) ?? value.range(of: " in ", options: .backwards)
            else { return nil }
            group = String(value[divider.upperBound...])
            item = String(value[..<divider.lowerBound].dropFirst(prefix.count))
            if group.hasPrefix("the ") { group.removeFirst(4) }
            if group.hasSuffix(" menu") { group.removeLast(5) }
            else if !["file", "edit", "view", "format", "window", "history", "go", "tab", "tools"].contains(group) {
                return nil
            }
        }
        let words = Set(SkyDipImpact.normalized(value).split(separator: " "))
        guard !item.isEmpty, !group.isEmpty, group.count <= 32, item.count <= 80,
              !["apple", "services", "applications", "recent items", "open recent", "help", "develop", "debug"].contains(group),
              words.isDisjoint(with: ["if", "then", "or", "and", "unless", "not", "instead", "except", "never", "paste",
                                      "copy", "cut", "shell", "execute", "script", "launch", "clear", "password",
                                      "account", "sign", "log", "switch", "authentication", "shortcut", "command"]),
              SkyDipInput.safeLabel(item) || common[name(item)] == group,
              SkyDipInput.safeLabel(group) || group == "format" || group == "file" else { return nil }
        return Self(menu: group, label: name(item))
    }

    package func matches(_ title: String) -> Bool {
        SkyDipImpact.reviewable(title) && Self.name(title) == label
    }
}
