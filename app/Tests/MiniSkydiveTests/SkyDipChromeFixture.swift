import AppKit
import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

/// Opt-in, process-bound integration. The host supplies a disposable Chrome
/// process and verifies its last_used preference again after normal termination.
@Suite(.serialized) @MainActor
struct SkyDipChromeFixture {
    static nonisolated let enabled = ProcessInfo.processInfo.environment["SKYDIP_TEST_CHROME_PID"] != nil

    @Test(.enabled(if: enabled))
    func chooseByVoiceAndClose() async throws {
        let env = ProcessInfo.processInfo.environment
        let pid = try #require(Int32(env["SKYDIP_TEST_CHROME_PID"] ?? ""))
        let path = try #require(env["SKYDIP_TEST_CHROME_ROOT"])
        let canonical = try #require(realpath(path, nil))
        defer { free(canonical) }
        let resolved = String(cString: canonical)
        try #require(resolved.hasPrefix("/private/tmp/") || resolved.hasPrefix("/private/var/folders/"))
        let root = URL(fileURLWithPath: resolved)
        let lock = try FileManager.default.destinationOfSymbolicLink(atPath: root.appendingPathComponent("SingletonLock").path)
        try #require(lock.hasSuffix("-\(pid)"))
        func state() throws -> [String: Any] {
            let data = try Data(contentsOf: root.appendingPathComponent("Local State"))
            let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            return try #require(json["profile"] as? [String: Any])
        }
        let initial = try state()
        let names = try #require(initial["info_cache"] as? [String: [String: Any]])
        try #require(names["Default"]?["name"] as? String == "Alex Parker")
        try #require(names["Profile 1"]?["name"] as? String == "Keiran Bell")
        try #require(initial["last_used"] as? String != "Profile 1")
        let input = SkyDipInput(scopedPID: pid)
        let picker = try #require(await input.target())
        try #require(picker.bundleID == "com.google.Chrome" && picker.pid == pid)
        let desk = Desk(input: input)
        desk.drive = true
        desk.direct = true
        let old = UserDefaults.standard.object(forKey: "DisplayName")
        defer { UserDefaults.standard.set(old, forKey: "DisplayName"); desk.stop(); desk.mute() }
        desk.displayName = "Keiran Bell"
        let factory = try #require(await SkyDipSpeech.installedAnalyzer(name: desk.displayName))
        let verifier = try SkyDipVoiceMatrix.voicePack()
        defer { verifier?.retire(immediate: true) }
        func speak(_ phrase: String) async throws -> String {
            try #require(NSWorkspace.shared.frontmostApplication?.processIdentifier == pid)
            let start = ContinuousClock.now
            let replay = try await SkyDipVoiceMatrix.recognize(voice: "Samantha", phrase: phrase, factory: factory,
                                                              desk: desk, verifier: verifier)
            try #require(replay.transcripts.count == 1)
            let deadline = ContinuousClock.now.advanced(by: .seconds(6))
            while desk.working, ContinuousClock.now < deadline, desk.review == nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(desk.review == nil && !desk.working)
            let receipt = try #require(desk.mostRecentReceipt)
            try #require(receipt.id == desk.interaction)
            let finished = try #require(receipt.phases[.receipt])
            try #require(finished >= start)
            let d = replay.lastSample.duration(to: finished).components
            let elapsed = Int(Double(d.seconds) * 1000 + Double(d.attoseconds) / 1e15)
            let result = "CHROME voice=\(replay.transcripts[0]) final_ms=\(replay.ms) result_ms=\(elapsed) total_with_synthesis=\(start.duration(to: .now)) status=\(desk.status)\n"
            FileHandle.standardOutput.write(Data(result.utf8))
            return desk.status
        }
        let front = try await speak("Open Chrome")
        #expect(front.hasSuffix("Chrome is in front."))
        let selected = try await speak("Click on the profile with my name on it")
        try #require(selected == "Opened Keiran Bell.")
        let browser = try #require(await input.target())
        try #require(!browser.sameIdentity(as: picker))
        if env["SKYDIP_CHROME_TABS"] == "1" {
            let opened = try await speak("Open a new tab")
            #expect(opened == "New tab ready for search.")
            for attempt in 0..<3 {
                let switched = try await speak(attempt == 1 ? "Go to the previous tab" : "Switch to the next tab")
                #expect(switched == "Switched tab.")
            }
            let last = try await speak("Go to the last tab")
            #expect(last == "Switched to tab 2." || last == "Already on tab 2.")
            let other = try await speak("Go to the other tab")
            #expect(other == "Switched to tab 1.")
            let closed = try await speak("Close this tab")
            #expect(closed == "Closed the tab.")
        }
        let closed = try await speak("Close Chrome")
        #expect(closed == "Closed the window.")
        #expect(await input.target() == nil)
    }
}
