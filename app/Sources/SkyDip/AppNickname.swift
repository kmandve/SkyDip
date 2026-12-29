import Foundation
import MiniSkydiveKit
import SwiftUI

/// A private, exact alternative name for one known application. Never
/// interpolate a nickname into a goal, quoted text, keypress or model reply.
struct AppNickname: Equatable, Identifiable {
    let name: String
    let app: String
    let bundle: String
    var id: String { name.lowercased() }
    static let limit = 20
    private static let key = "AppNicknames"

    init?(name raw: String, app: String) {
        guard raw.utf8.count <= 90, app.utf8.count <= 128,
              raw.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " }) else { return nil }
        let name = raw.split(separator: " ").joined(separator: " ")
        let app = app.trimmingCharacters(in: .whitespaces)
        let terms = Set(name.lowercased().split(separator: " "))
        guard (3...40).contains(name.count), name.first?.isLetter == true,
              terms.isDisjoint(with: ["actually", "stop", "cancel", "pause", "not", "no", "then", "or", "if", "and",
                                      "window", "windows", "tab", "tabs", "link", "button", "profile", "here", "that",
                                      "this", "next", "previous", "last", "current", "back", "other", "selected"]),
              !SkyDipIntent.startsAction(name), SkyDipInput.safeLabel(name), SkyDipApplications.resolve(name) == nil,
              let bundle = SkyDipApplications.resolve(app),
              SkyDipCommand.parse("open " + app) == .openApp(bundle) else { return nil }
        self.name = name
        self.app = app
        self.bundle = bundle
    }

    static func canonical(_ text: String, in items: [Self]) -> String {
        let request = SkyDipIntent.canonical(text)
        guard !items.isEmpty, request.utf8.count <= 120 else { return request }
        let lower = request.lowercased()
        guard let verb = ["open ", "launch ", "switch to "].first(where: lower.hasPrefix),
              let match = items.first(where: { $0.id == lower.dropFirst(verb.count) }),
              SkyDipApplications.resolve(match.name) == nil,
              SkyDipApplications.resolve(match.app) == match.bundle else { return request }
        return "open " + match.app
    }

    static func saved(_ prefs: UserDefaults) -> [Self] {
        guard let rows = prefs.array(forKey: key) as? [[String]], rows.count <= limit else { return [] }
        var seen = Set<String>()
        return rows.compactMap { pair in
            guard pair.count == 3, let item = Self(name: pair[0], app: pair[1]),
                  item.bundle == pair[2], seen.insert(item.id).inserted else { return nil }
            return item
        }
    }

    static func save(_ items: [Self], in prefs: UserDefaults) {
        if items.isEmpty { prefs.removeObject(forKey: key) }
        else { prefs.set(items.map { [$0.name, $0.app, $0.bundle] }, forKey: key) }
    }
}

extension Desk {
    var speechVocabulary: String { ([vocabulary] + nicknames.map(\.name)).joined(separator: ", ") }

    func setNickname(_ item: AppNickname, defaults: UserDefaults = .standard) -> Bool {
        guard !paused, !working, !listening, review == nil, nicknames.count < AppNickname.limit,
              !nicknames.contains(where: { $0.id == item.id }) else { return false }
        nicknames.append(item)
        AppNickname.save(nicknames, in: defaults)
        return true
    }

    func removeNickname(_ item: AppNickname, defaults: UserDefaults = .standard) {
        guard !paused, !working, !listening, review == nil else { return }
        nicknames.removeAll { $0 == item }
        AppNickname.save(nicknames, in: defaults)
    }
}

struct NicknameSettings: View {
    @ObservedObject var desk: Desk
    @State private var name = ""
    @State private var app = ""
    @State private var warning = ""

    var body: some View {
        Section {
            ForEach(desk.nicknames) { item in
                HStack {
                    Text(item.name).lineLimit(1)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Text(item.app).lineLimit(1).foregroundStyle(.secondary)
                    Spacer()
                    Button { desk.removeNickname(item) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).accessibilityLabel("Remove nickname \(item.name)")
                }
            }
            if desk.nicknames.count < AppNickname.limit {
                HStack(spacing: 12) {
                    TextField("Nickname", text: $name, prompt: Text("Work browser"))
                    TextField("App", text: $app, prompt: Text("Google Chrome"))
                    Button("Add") {
                        guard let item = AppNickname(name: name, app: app) else {
                            warning = "Use a short new name and an exact app name, such as Google Chrome."
                            return
                        }
                        guard desk.setNickname(item) else { warning = "That nickname is already in use."; return }
                        app = ""; name = ""; warning = ""
                    }.disabled(name.isEmpty || app.isEmpty)
                }
            }
        } header: { Text("App nicknames") } footer: {
            if !warning.isEmpty { Text(warning).foregroundStyle(SkyColor.warning) }
            else { Text("Say “Open Work browser” to launch an app with your own name for it. Nicknames stay on this Mac.") }
        }
        .disabled(desk.working || desk.listening || desk.review != nil)
    }
}
