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
        #expect(!record.contains("Chrome") && !record.contains("Open"))
        if !desk.displayName.isEmpty { #expect(!record.contains(desk.displayName)) }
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
        desk.voice.onText?("SkyDip, stop", false)
        #expect(!session.active && session.attempts == 2)
        desk.endPractice()
        #expect(!session.active && desk.practice == nil)
    }

    @Test func retryStaysMutedAndRestartsWithoutRelabelingAMiss() throws {
        let desk = Desk()
        desk.connect()
        desk.beginPractice()
        let session = try #require(desk.practice)
        let first = session.goal
        session.prepareTrial(hold: true)
        session.empty()
        session.retry()
        #expect(!session.active && !session.unrated && session.goal == first)
        #expect(session.retries == 1 && session.rows.isEmpty)
        session.prepareTrial(hold: true)
        session.heard("open Chrome", final: true)
        session.rate(.right)
        #expect(session.rows.count == 1 && session.goal != first)
        #expect(session.rows.first?.retried == true)
        session.prepareTrial(hold: true)
        session.heard("private", final: false)
        session.restart()
        session.heard("late", final: true)
        #expect(session.goal == first && !session.active && !session.unrated && session.preview.isEmpty)
        #expect(session.rows.isEmpty && session.retries == 0 && session.observationSeconds == 0)
        desk.endPractice()
    }

    @Test func practiceSeparatesNegationQuestionDictationAndPlans() {
        #expect(VoiceReadback("Next tab").kind == .command)
        #expect(VoiceReadback("Next time").kind == .clarify)
        #expect(VoiceReadback("How do I open Chrome?").kind == .answer)
        #expect(VoiceReadback("Don't open Chrome").kind == .refusal)
        #expect(VoiceReadback("Type the words open Chrome").kind == .dictation)
        #expect(VoiceReadback("Open Chrome then close Chrome").kind == .plan)
    }

    @Test func compareOnlyStoresVotesAndDiscardedTranscriptsCannotAct() throws {
        let desk = Desk(input: SkyDipInput(observe: { Issue.record("No observation"); return nil }) { _, _, _ in
            Issue.record("No input")
            return .unavailable
        })
        desk.connect()
        desk.beginPractice()
        let practice = try #require(desk.practice)
        practice.prepareTrial(hold: true)
        let spoken = SkyDipSpeechChoice(apple: "misheard", parakeet: "Open Chrome")
        desk.voice.onComparison?(spoken)
        #expect(practice.unrated && !practice.active && practice.pair?.apple == "misheard")
        practice.vote(apple: false, other: true)
        #expect(practice.pair == nil && practice.preview.isEmpty && practice.rows.first?.route == .command)
        #expect(practice.rows.first?.apple == false && practice.rows.first?.parakeet == true)
        practice.prepareTrial(hold: true)
        desk.voice.onComparison?(SkyDipSpeechChoice(apple: "misheard", second: "Open Chrome", engine: .qwen))
        practice.vote(apple: false, other: true)
        #expect(practice.rows.last?.qwen == true && practice.rows.last?.parakeet == nil)
        let data = try JSONEncoder().encode(practice.rows)
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains("misheard") && !json.contains("Chrome"))
        desk.voice.onComparison?(spoken)
        #expect(practice.pair == nil && !desk.working)
        desk.endPractice()
        desk.voice.onComparison?(spoken)
        #expect(desk.transcriptChoice == nil && !desk.working)
    }

    @Test func alternateNeverExecutesAndPrivacyPauseInvalidatesTheChoice() {
        let desk = Desk()
        desk.connect()
        desk.listening = true
        desk.pushing = true
        desk.voice.onActivity?()
        let spoken = SkyDipSpeechChoice(apple: "Close Chrome", parakeet: "Open Chrome")
        desk.voice.onComparison?(spoken)
        #expect(desk.transcriptChoice != nil && !desk.listening && !desk.working && desk.review == nil)
        desk.privacyPause()
        desk.editTranscript(id: spoken.id, secondary: true)
        #expect(desk.transcriptChoice == nil && desk.prompt.isEmpty && !desk.working)
    }

    @Test func aSpeechChoiceDoesNotOverwriteATypedCorrection() {
        let desk = Desk()
        let pair = SkyDipSpeechChoice(apple: "Open music", parakeet: "Open movies")
        desk.transcriptChoice = pair
        desk.prompt = "Find my notes instead"
        desk.editTranscript(id: pair.id, secondary: true)
        #expect(desk.prompt == "Find my notes instead" && !desk.working)
        desk.prompt = ""
        desk.editTranscript(id: pair.id, secondary: true)
        #expect(desk.prompt == "Open movies" && desk.transcriptChoice == nil)
        #expect(!desk.working)
    }

    @Test func personalSpellingHintsAreBoundedAndCannotCreateCommands() {
        let raw = "Blender, Ableton Live\nblender,  , Arc, Chrome, Studio 6, open tab, "
        let hints = SkyDipSpeech.hints(name: "Example Owner", vocabulary: raw + String(repeating: "a", count: 90))
        #expect(hints.first == "Example Owner")
        #expect(hints.filter { $0.lowercased() == "blender" }.count == 1)
        #expect(hints.filter { $0 == "Chrome" }.count == 1)
        #expect(hints.contains("Ableton Live") && hints.contains("Studio 6"))
        #expect(!hints.contains("open tab") && !hints.contains("") && hints.allSatisfy { $0.count < 90 })
        #expect(SkyDipSpeech.hints(name: "", vocabulary: (0...100).map { "Instrument \($0)" }.joined(separator: ",")).count <= 64)
        #expect(SkyDipCommand.parse("Blender") == nil)
    }

    @Test func voiceSamplesRequireExplicitSaveAndDeleteOnlySampleBatches() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let store = VoiceSampleStore(directory: base.appendingPathComponent("samples"))
        let sample = VoiceSample(id: 0, prompt: "test", audio: Data(repeating: 12, count: 8192), readyMS: 80)
        #expect(try store.saved().isEmpty)
        #expect(!fm.fileExists(atPath: store.directory.path))
        #expect(throws: SkyDipBlock.self) { try store.save([]) }
        let file = try store.save([sample])
        let saved = try JSONDecoder().decode([VoiceSample].self, from: Data(contentsOf: file))
        #expect(saved.first?.audio == sample.audio)
        let permissions = try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o600)
        let other = store.directory.appendingPathComponent("unrelated.json")
        try Data([1]).write(to: other)
        let link = store.directory.appendingPathComponent("hold-\(UUID().uuidString).json")
        try fm.createSymbolicLink(at: link, withDestinationURL: other)
        #expect(try store.saved().count == 1)
        try store.erase()
        #expect(!fm.fileExists(atPath: file.path))
        #expect(fm.fileExists(atPath: other.path) && fm.fileExists(atPath: link.path))
        let desk = Desk()
        desk.connect()
        desk.beginPractice()
        let practice = try #require(desk.practice)
        practice.mode = .samples
        practice.prepareTrial(hold: true)
        desk.voice.onText?("open Chrome", true)
        #expect(practice.samples.isEmpty && practice.preview.isEmpty && !desk.working)
        practice.stop()
    }
}
