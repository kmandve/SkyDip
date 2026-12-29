import Foundation
import MiniSkydiveKit

/// A marker never grants permission. A later explicit request can reference
/// this object only while the original window and its contents still match.
struct ControlHint {
    let view: SkyDipView
    let item: SkyDipCandidate
    static let lifetime: TimeInterval = 12

    private static let roles = [" button", " field", " link", " checkbox", " check box", " text box",
                                " toggle", " menu", " icon", " slider", " control", " switch"]

    static func visibleText(_ label: String) -> String {
        let name = label.lowercased()
        guard let role = roles.first(where: name.hasSuffix) else { return label }
        return String(label.dropLast(role.count))
    }

    static func request(_ text: String) -> String? {
        let raw = text.trimmingCharacters(in: CharacterSet(charactersIn: " .!?…"))
        let lower = raw.lowercased()
        let locate = ["show me where ", "show where ", "point to ", "point out ", "point at ",
                      "highlight ", "mark ", "can you point to ", "could you point to ",
                      "would you point to ", "please point to "]
        for prefix in locate where lower.hasPrefix(prefix) {
            var name = String(raw.dropFirst(prefix.count))
            if prefix.contains("where ") {
                if name.lowercased().hasSuffix(" is") { name.removeLast(3) }
                if name.lowercased().hasPrefix("to click ") { name.removeFirst(9) }
            }
            return name
        }
        guard roles.contains(where: lower.hasSuffix) else { return nil }
        for prefix in ["show me ", "where is ", "where's ", "where’s ", "where can i find "]
            where lower.hasPrefix(prefix) { return String(raw.dropFirst(prefix.count)) }
        return nil
    }

    static func followUp(_ text: String) -> Bool {
        ["do it", "click it", "press it", "click the highlighted one", "click the marked one"]
            .contains(text.lowercased())
    }

    func resolve(_ fresh: SkyDipView, now: TimeInterval) throws -> SkyDipCandidate {
        guard view.complete, fresh.complete, fresh.time >= view.time, now >= fresh.time,
              now - view.time <= Self.lifetime, view.target == fresh.target,
              view.visibleText == fresh.visibleText, view.candidates == fresh.candidates,
              fresh.candidates.filter({ $0.key == item.key }) == [item],
              (try? fresh.unique(item)) == item else { throw SkyDipBlock.changed }
        return item
    }
}
