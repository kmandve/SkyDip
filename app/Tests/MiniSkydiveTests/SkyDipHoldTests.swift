import Foundation
import Testing
@testable import MiniSkydiveKit

@MainActor
struct SkyDipHoldTests {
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
