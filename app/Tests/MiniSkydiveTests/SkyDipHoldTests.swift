import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

@MainActor
struct SkyDipHoldTests {
    @Test func choicePersistsOnlyAfterRegistrationAndDoesNotCommitALiveHold() throws {
        let name = "test.SkyDip." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        let desk = Desk()
        var submitted: [HoldShortcut] = []
        desk.rebindHold = { key in submitted.append(key); return key != .option }
        desk.useShortcut(.controlOption, prefs: prefs)
        #expect(HoldShortcut.saved(prefs) == .controlOption)
        desk.useShortcut(.option, prefs: prefs)
        #expect(submitted == [.controlOption, .option, .controlOption])
        #expect(desk.holdShortcut == .controlOption && desk.holdShortcutAvailable)
        #expect(HoldShortcut.saved(prefs) == .controlOption)
        #expect(!desk.shortcutNotice.isEmpty)
        desk.listening = true
        desk.useShortcut(.standard, prefs: prefs)
        #expect(submitted.count == 3)
        desk.mute()
        desk.useShortcut(.none, prefs: prefs)
        #expect(HoldShortcut.saved(prefs) == HoldShortcut.none && !desk.holdShortcutAvailable)
        #expect(desk.shortcutNotice.isEmpty)
    }

    @Test func oneRecordingPerPhysicalHold() {
        let monitor = GlobalHotkeyMonitor()
        var events = [Bool]()
        var toggles = 0
        monitor.onVoiceHold = { events.append($0) }
        monitor.onToggleVoiceMute = { toggles += 1 }
        let hold = GlobalHotkeyMonitor.holdID
        monitor.dispatchHotkey(hold, down: false)
        monitor.dispatchHotkey(hold, down: true)
        monitor.dispatchHotkey(hold, down: true)
        monitor.dispatchHotkey(hold, down: false)
        monitor.dispatchHotkey(hold, down: false)
        #expect(events == [true, false])
        monitor.dispatchHotkey(GlobalHotkeyAction.toggleVoice.rawValue, down: true)
        monitor.dispatchHotkey(GlobalHotkeyAction.toggleVoice.rawValue, down: false)
        #expect(toggles == 1)
        monitor.dispatchHotkey(hold, down: true)
        monitor.beginRecording()
        monitor.dispatchHotkey(hold, down: true)
        #expect(events == [true, false, true, false])
        monitor.stop()
        #expect(events.count == 4)
    }
}
