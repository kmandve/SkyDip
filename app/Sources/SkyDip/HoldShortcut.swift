import AppKit
import SwiftUI

enum HoldShortcut: String, CaseIterable {
    case option, controlOption, standard, none
    static let preference = "SkyDipHoldShortcut"

    static func saved(_ prefs: UserDefaults = .standard) -> Self {
        prefs.string(forKey: preference).flatMap(Self.init(rawValue:)) ?? .standard
    }

    var flags: NSEvent.ModifierFlags? {
        switch self {
        case .option: return [.option]
        case .controlOption: return [.control, .option]
        case .standard: return [.control, .option, .command]
        case .none: return nil
        }
    }

    var name: String {
        switch self {
        case .option: return "⌥ Space"
        case .controlOption: return "⌃ ⌥ Space"
        case .standard: return "⌃ ⌥ ⌘ Space"
        case .none: return "Bar only"
        }
    }
}

extension Desk {
    func useShortcut(_ next: HoldShortcut, prefs: UserDefaults = .standard) {
        guard !listening, !working, review == nil else { return }
        if rebindHold(next) {
            holdShortcut = next
            holdShortcutAvailable = next != .none
            shortcutNotice = ""
            prefs.set(next.rawValue, forKey: HoldShortcut.preference)
        } else {
            // Never displace another app's binding or announce an unavailable key.
            holdShortcutAvailable = rebindHold(holdShortcut) && holdShortcut != .none
            shortcutNotice = "\(next.name) is unavailable. " +
                (holdShortcutAvailable ? "Keep using \(holdShortcut.name)." : "Use Hold to talk on the bar.")
        }
    }
}

struct HoldShortcutPicker: View {
    @ObservedObject var desk: Desk
    var body: some View {
        Picker("Hold to talk", selection: Binding(get: { desk.holdShortcut }, set: { desk.useShortcut($0) })) {
            ForEach(HoldShortcut.allCases, id: \.self) { choice in
                Text(choice.name).tag(choice)
            }
        }.disabled(desk.listening || desk.working || desk.review != nil)
        if !desk.shortcutNotice.isEmpty {
            Text(desk.shortcutNotice).foregroundStyle(.orange).font(.callout)
        } else if !desk.holdShortcutAvailable && desk.holdShortcut != .none {
            Text("This shortcut is in use. Pick another or hold the button on the bar.")
                .foregroundStyle(.secondary).font(.callout)
        }
    }
}
