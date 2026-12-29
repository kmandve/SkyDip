import Foundation
import Testing
@testable import SkyDip
import MiniSkydiveKit

@MainActor struct SkyDipNicknameTests {
    @Test func anAliasMeansOneLaunchAndNeverRewritesThePayload() throws {
        let item = try #require(AppNickname(name: "  My Work   Browser ", app: "Google Chrome"))
        #expect(item.name == "My Work Browser")
        for text in ["Open my work browser", "Switch to MY WORK BROWSER", "Please launch My Work Browser."] {
            let value = AppNickname.canonical(text, in: [item])
            #expect(SkyDipCommand.parse(value) == .openApp("com.google.Chrome"))
            #expect(VoiceReadback(text, nicknames: [item]).kind == .command)
        }
        for text in ["Type the words open my work browser", "Don't open my work browser", "Click My Work Browser",
                     "Quit my work browser", "Open my work browser then type hey", "Open my work browser?",
                     "How do I open my work browser?", "Switch to my work browser window"] {
            #expect(AppNickname.canonical(text, in: [item]) == SkyDipIntent.canonical(text))
        }
        for bad in ["Safari", "Open Slack", "close", "new tab", "x", "Notes then send",
                    "that window", "an app?", "my profile", "foo\nbar", "Your account"] {
            #expect(AppNickname(name: bad, app: "Calendar") == nil)
        }
        for bad in ["Terminal", "AppleScript", "Safari then click", "file://foo", "Notes and launch Chrome"] {
            #expect(AppNickname(name: "meeting diary", app: bad) == nil)
        }
    }

    @Test func userCanInspectAndRemoveNicknamesWithoutChangingPermissions() throws {
        let name = "SkyDipNicknames-" + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        prefs.set(false, forKey: "AllowControl")
        let desk = Desk(service: Service(localOnly: true))
        desk.restorePreferences(prefs)
        let item = try #require(AppNickname(name: "daily planner", app: "Calendar"))
        #expect(desk.setNickname(item, defaults: prefs))
        #expect(!desk.setNickname(item, defaults: prefs))
        #expect(desk.speechVocabulary.contains(item.name))
        let next = Desk(service: Service(localOnly: true))
        next.restorePreferences(prefs)
        #expect(next.nicknames == [item] && !next.drive && !next.direct && !next.consent)
        next.removeNickname(item, defaults: prefs)
        #expect(next.nicknames.isEmpty && AppNickname.saved(prefs).isEmpty)
    }
}
