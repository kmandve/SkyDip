import AppKit
import SwiftUI
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

@MainActor
struct SkyDipCompanionTests {
    @Test func disagreementHighlightsPreserveExactTypedContentsAndWordOrder() {
        let source = "Switch to the next time."
        let other = "Switch to the next tab."
        let result = TranscriptDifference.emphasis(in: source, against: other)
        #expect(result.map { String(source[$0]) } == ["time."])
        let repeated = "Type  15 15 42!"
        #expect(TranscriptDifference.emphasis(in: repeated, against: "Type 15 42!").count == 1)
        #expect(TranscriptDifference.emphasis(in: source, against: source).isEmpty)
        #expect(TranscriptDifference.emphasis(in: source, against: nil).isEmpty)
        #expect(!TranscriptDifference.emphasis(in: "Open?", against: "Open").isEmpty)
    }
    @Test func requestReceiptsNeverFinishTwiceOrReplayLateWork() async {
        let desk = Desk()
        var traces = [RequestTrace]()
        desk.onReceipt = { traces.append($0) }
        desk.run("")
        #expect(traces.count == 1 && traces[0].outcome == .rejected)
        let trace = RequestTrace()
        desk.run("Next tab", timing: trace)
        desk.stop()
        await Task.yield()
        desk.finishTrace(trace.id, as: .finished)
        #expect(traces.count == 2 && traces.last?.id == trace.id && traces.last?.outcome == .stopped)
        #expect(traces.last?.phases[.receipt] != nil && traces.last?.phases[.commit] != nil)
        desk.privacyPause()
        #expect(desk.mostRecentReceipt == nil)
    }
    @Test func exampleOnlyPrefillsAnEmptyIdleBar() {
        let desk = Desk()
        desk.drive = true
        desk.direct = true
        #expect(desk.prefillExample("Show windows"))
        #expect(desk.prompt == "Show windows" && !desk.working && !desk.listening && desk.review == nil)
        #expect(!desk.prefillExample("Close this tab") && desk.prompt == "Show windows")
        desk.prompt = ""
        desk.canContinue = true
        #expect(!desk.prefillExample("Next tab") && desk.prompt.isEmpty)
        desk.canContinue = false
        desk.privacyPause()
        #expect(!desk.prefillExample("Show windows") && desk.prompt.isEmpty)
    }
    @Test func ambiguousSpeechHasNoActionOrModelAuthority() {
        let desk = Desk()
        desk.drive = true
        desk.direct = true
        desk.run("Switch to the next time.", spoken: true)
        #expect(!desk.working && desk.suggestion == "Next tab" && desk.review == nil && !desk.didVerifyInput)
        desk.stop()
        #expect(desk.suggestion == nil)
        desk.run("Previous time.", spoken: true)
        #expect(!desk.working && desk.suggestion == "Previous tab")
        desk.privacyPause()
        #expect(desk.suggestion == nil)
        for transcript in ["Next time we’ll open a new tab", "Next time?", "Change my time",
                           "Do not go to the previous time", "Can we meet next time", "Open Chrome",
                           "How do I switch to the next tab?", "Close this tag"] {
            #expect(SkyDipSpeech.suggestedTab(for: transcript) == nil)
        }
    }

    @Test func safetyStatesAndLiveStatus() {
        let desk = Desk()
        #expect(CompanionPhase(desk).label == "Voice off")
        desk.listening = true
        #expect(CompanionPhase(desk).label == "Listening")
        desk.working = true
        #expect(CompanionPhase(desk).label == "Working")
        desk.review = Review(title: "Review", details: "Select seat", accept: "Select")
        #expect(CompanionPhase(desk).label == "Review")
        desk.privacyPause()
        #expect(CompanionPhase(desk).label == "Paused")
        #expect(!desk.working && !desk.listening && !desk.direct)
    }

    @Test func listeningStatusDoesNotPromiseAudioBeforeInputArrives() {
        let desk = Desk()
        desk.connect()
        desk.listening = true
        desk.voice.onInputReady?(false)
        #expect(CompanionPhase(desk).label == "Starting")
        desk.voice.onInputReady?(true)
        #expect(CompanionPhase(desk).label == "Listening")
        desk.voice.onInputReady?(false)
        desk.mute()
        desk.voice.onInputReady?(true)
        #expect(CompanionPhase(desk).label == "Voice off")
        #expect(!desk.startingVoice)
        desk.privacyPause()
        desk.voice.onInputReady?(true)
        #expect(CompanionPhase(desk).label == "Paused")
    }

    @Test func savedPositionIsScreenBounded() {
        let display = CGRect(x: -1600, y: 40, width: 1600, height: 960)
        let size = CGSize(width: 560, height: 520)
        let position = CompanionPosition.fit(CGPoint(x: -150, y: 910), size: size, on: display)
        #expect(display.contains(CGRect(origin: position, size: size)))
        #expect(CompanionPosition.fit(CGPoint(x: -1400, y: 67), size: size, on: display) == CGPoint(x: -1400, y: 67))
    }

    @Test func shortAcknowledgmentsDoNotHideQuestionsOrProblems() {
        let desk = Desk()
        desk.drive = true
        desk.caption = "Switch tabs"
        desk.route = .sail
        desk.didVerifyInput = true
        desk.status = "Switched tab."
        #expect(desk.mayCollapse && desk.outcomeTitle == "Switched tab.")
        #expect(desk.routeLabel == "On this Mac")
        desk.working = true
        #expect(!desk.mayCollapse)
        desk.working = false
        desk.responseRoute = .sail
        desk.answer = "The first offer."
        #expect(!desk.mayCollapse && desk.routeLabel == "DeepSeek · Sail")
        desk.answer = ""
        desk.issue = true
        #expect(!desk.mayCollapse && desk.outcomeTitle == "Needs attention")
        desk.interaction = UUID()
        #expect(!desk.didVerifyInput && !desk.issue && desk.responseRoute == nil)
    }

    static nonisolated let snapshots = ProcessInfo.processInfo.environment["SKYDIP_RENDER_DIRECTORY"]
    @Test(.enabled(if: snapshots != nil))
    func offscreenPreviews() async throws {
        let folder = URL(fileURLWithPath: try #require(Self.snapshots), isDirectory: true)
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let desk = Desk()
        let old = UserDefaults.standard.object(forKey: "DisplayName")
        defer { UserDefaults.standard.set(old, forKey: "DisplayName"); desk.privacyPause() }
        desk.displayName = "Keiran Bell"
        desk.holdShortcut = .standard
        desk.holdShortcutAvailable = true
        desk.drive = true
        desk.direct = true
        func draw<V: View>(_ name: String, _ root: V, width: CGFloat, scheme: ColorScheme) async throws {
            let view = NSHostingView(rootView: root.environment(\.colorScheme, scheme))
            view.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            view.layoutSubtreeIfNeeded()
            let size = view.fittingSize
            #expect(size.width <= width + 1 && size.height > 40 && size.height < 780)
            view.frame = NSRect(origin: .zero, size: size)
            let panel = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.contentView = view
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            let data = try #require(rep.representation(using: .png, properties: [:]))
            let name = name + (scheme == .dark ? "-dark" : "-light")
            try data.write(to: folder.appendingPathComponent(name + ".png"), options: .withoutOverwriting)
            print("render \(name) \(Int(size.width)) × \(Int(size.height)) pts")
            panel.contentView = nil
        }
        let cursor = AgentCursor()
        let mark = cursor.mark
        mark.layoutInfo = CursorLayout(quartz: CGPoint(x: 320, y: 320), screens: [CGRect(x: 0, y: 0, width: 800, height: 800)])
        mark.frame = CGRect(x: 0, y: 0, width: 216, height: 112)
        let rep = try #require(mark.bitmapImageRepForCachingDisplay(in: mark.bounds))
        mark.cacheDisplay(in: mark.bounds, to: rep)
        let image = try #require(rep.representation(using: .png, properties: [:]))
        try image.write(to: folder.appendingPathComponent("cursor.png"), options: .withoutOverwriting)
        for scheme in [ColorScheme.light, .dark] {
            desk.caption = ""
            desk.answer = ""
            desk.status = Desk.welcome
            desk.review = nil
            desk.listening = false
            desk.working = false
            desk.route = .sail
            let practice = VoicePractice(desk.voice, device: "Studio microphone")
            let demo = VoicePracticeView(desk: desk, session: practice, standalone: true)
                .frame(width: 526, height: 510).background(Color(nsColor: .windowBackgroundColor))
            try await draw("practice", demo, width: 526, scheme: scheme)
            let pair = SkyDipSpeechChoice(apple: "Switch to the next time.", parakeet: "Switch to the next tab.")
            practice.prepareTrial(hold: true)
            practice.compare(pair)
            try await draw("comparison", demo, width: 526, scheme: scheme)
            let bar = Companion(desk: desk, close: {}, resize: { _ in })
            try await draw("bar", bar, width: Companion.width, scheme: scheme)
            desk.transcriptChoice = SkyDipSpeechChoice(apple: "Open Mail", second: "Open Maps", engine: .qwen)
            desk.status = Desk.repeatWhisper
            try await draw("transcript", bar, width: Companion.width, scheme: scheme)
            desk.transcriptChoice = nil
            desk.didVerifyInput = true
            desk.caption = "Next tab"
            desk.status = "Switched tab."
            try await draw("receipt", bar, width: Companion.width, scheme: scheme)
            desk.didVerifyInput = false
            desk.responseRoute = .sail
            desk.caption = "Which train gets me there before noon?"
            desk.answer = "Take the 9:15 express. It arrives at 11:35, with 25 minutes to spare."
            desk.status = "Answer ready."
            try await draw("answer", bar, width: Companion.width, scheme: scheme)
            desk.working = true
            desk.review = Review(title: "Share with Sail and DeepSeek?", details: "Compare the departures, ignoring unavailable seats. Return only the earliest arrival.", accept: "Share for this task", note: "Only this task in this window.")
            try await draw("review", bar, width: Companion.width, scheme: scheme)
            let editor = SkyDipTarget(pid: 42, bundleID: "com.apple.TextEdit",
                                      windowTitle: "Travel notes", bounds: .zero)
            let writing = try #require(WritingReview(.draft("Take the express train at 9:15."), in: editor))
            desk.review = Review(title: writing.title, details: "", accept: writing.verb, writing: writing)
            try await draw("writing", bar, width: Companion.width, scheme: scheme)
            desk.review = Review(title: "Allow “Delete sample” once?", details: "Practice · Travel notes\n\nThis can remove data. Check the selection first.", accept: "Confirm once", note: "Click to confirm. Voice cannot approve this.", impact: .destructive)
            try await draw("protect", bar, width: Companion.width, scheme: scheme)
            desk.review = nil
            desk.working = false
            let entries = [("Notes", "Weekend itinerary"), ("Safari", "Train times"),
                           ("Preview", "Map.pdf"), ("Safari", "Museum opening hours")].enumerated().map { i, row in
                SkyDipWindow(target: .init(pid: -Int32(i + 1), bundleID: "org.example.app", windowTitle: row.1,
                                           bounds: .zero), app: row.0, minimized: i == 2)
            }
            desk.windowOffer = WindowOffer(entries: entries, origin: entries[0].target, pid: -1, expires: .infinity)
            try await draw("windows", bar, width: Companion.width, scheme: scheme)
            desk.windowOffer = nil
            desk.listening = true
            desk.caption = "Compare the train times in both windows"
            desk.answer = ""
            desk.status = "Listening"
            desk.level = 0.42
            try await draw("voice", bar, width: Companion.width, scheme: scheme)
            desk.listening = false
            desk.level = 0
            for tab in [0, 1, 2, 5] {
                try await draw("settings-\(tab)", OptionsView(desk: desk, tab: tab, testInputName: "Studio microphone"), width: OptionsView.width, scheme: scheme)
            }
        }
    }
}
