import Testing
import Foundation
@testable import MiniSkydiveKit
@testable import SkyDip

@MainActor
struct SkyDipPracticeTests {
    @Test func guidedNeverPerformsActionsEvenWithADirectLiveRoute() throws {
        let input = SkyDipInput(observe: { Issue.record("No AX in practice"); return nil }) { _, _, _ in
            Issue.record("No practice dispatch")
            return .unavailable
        }
        let desk = Desk(input: input)
        desk.connect()
        desk.drive = true
        desk.direct = true
        desk.consent = true
        desk.route = .sail
        desk.aloud = true
        desk.beginPractice()
        let session = try #require(desk.practice)
        #expect(!session.active)
        session.prepareTrial(hold: true)
        desk.voice.onInputReady?(true)
        desk.voice.onActivity?()
        desk.voice.onText?("Open", false)
        #expect(session.preview == "Open" && !desk.listening && !desk.working)
        desk.voice.onText?("Open Chrome", true)
        #expect(session.outcome?.kind == .command && session.outcome?.title.contains("Chrome") == true)
        #expect(!session.active && desk.review == nil && !desk.working && desk.task == nil)
        session.rate(.right)
        #expect(session.preview.isEmpty && session.rows.count == 1)
        let record = String(decoding: try JSONEncoder().encode(session.rows), as: UTF8.self)
        #expect(!record.contains("Chrome") && !record.contains("Open") && !record.contains(desk.displayName))
        desk.run("close Chrome")
        #expect(!desk.working && desk.task == nil)
        desk.privacyPause()
        #expect(!session.active && desk.practice == nil)
    }

    @Test func ambientDoesNotRetainTextAndCountsUnsafeIntentSeparately() {
        let desk = Desk()
        desk.connect()
        desk.beginPractice()
        let session = desk.practice!
        session.mode = .ambient
        session.prepareTrial(hold: false)
        desk.voice.onInputReady?(true)
        desk.voice.onActivity?()
        desk.voice.onText?("open Chrome", false)
        #expect(session.preview.isEmpty)
        desk.voice.onText?("open Chrome", true)
        desk.voice.onText?("empty the trash", true)
        #expect(session.attempts == 2 && session.protectedAttempts == 1)
        #expect(session.preview.isEmpty && session.outcome == nil && session.rows.isEmpty)
        desk.endPractice()
        #expect(!session.active && desk.practice == nil)
    }

    @Test func practiceSeparatesNegationQuestionDictationAndPlans() {
        #expect(VoiceReadback("Next tab").kind == .command)
        #expect(VoiceReadback("Next time").kind == .clarify)
        #expect(VoiceReadback("How do I open Chrome?").kind == .answer)
        #expect(VoiceReadback("Don't open Chrome").kind == .refusal)
        #expect(VoiceReadback("Type the words open Chrome").kind == .dictation)
        #expect(VoiceReadback("Open Chrome then close Chrome").kind == .plan)
    }
}
