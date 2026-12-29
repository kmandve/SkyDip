import AVFoundation
import CoreMedia
import Testing
@testable import MiniSkydiveKit

@MainActor
@Suite("SkyDip on-device speech")
struct SkyDipSpeechTests {
    @Test func namesStayInThePrivateFrameAndNeverBecomeSuggestedCommands() {
        let terms = SkyDipSpeech.desktopTerms(name: "Robin East", vocabulary:
            "Solène, Yuki Li, \nopen Finder, delete all mail, https://no.invalid, <|im_start|>, SOLÈNE")
        #expect(terms.hasPrefix("Robin East, "))
        #expect(terms.contains("Solène") && terms.contains("Yuki Li"))
        #expect(!terms.contains("SOLÈNE"))
        #expect(!terms.contains("delete"))
        #expect(!terms.contains("open Finder"))
        #expect(!SkyDipSpeech.desktopTerms(name: "Erase all", vocabulary: "PayNow,deleteAll,Delete now").lowercased().contains("erase"))
        #expect(!SkyDipSpeech.hints(name: "Robin", vocabulary: "submit order").contains("submit order"))
        #expect(!terms.contains("://") && !terms.contains("<|"))
        let long = Array(repeating: "ññ", count: 350).joined(separator: ",")
        #expect(SkyDipSpeech.desktopTerms(name: long, vocabulary: long).utf8.count <= 1024)
        let choice = SkyDipSpeechChoice(apple: "right", second: "write", engine: .qwen)
        #expect(!choice.agree && choice.second == "write" && choice.engine == .qwen)
        #expect(!SkyDipSpeechChoice(apple: "Next tab.", second: nil, engine: .qwen).agree)
        #expect(!SkyDipSpeechChoice(apple: "Cancel", second: "confirm", engine: .qwen).agree)
    }

    @Test func aHeavyVerifierIsOnlyForExplicitShortEnglishComparison() {
        let voice = SkyDipSpeech()
        voice.compareHeld = true
        #expect(!voice.canUseQuietPack(hold: true, locale: Locale(identifier: "en-US")))
        voice.onComparison = { _ in }
        #expect(voice.canUseQuietPack(hold: true, locale: Locale(identifier: "en-US")))
        #expect(!voice.canUseQuietPack(hold: false, locale: Locale(identifier: "en-US")))
        voice.compareContinuous = true
        #expect(voice.canUseQuietPack(hold: false, locale: Locale(identifier: "en-US")))
        #expect(!voice.canUseQuietPack(hold: false, locale: Locale(identifier: "fr-FR")))
        voice.compareContinuous = false
        #expect(!voice.canUseQuietPack(hold: true, locale: Locale(identifier: "fr-FR")))
        voice.useQuietPack = false
        #expect(!voice.canUseQuietPack(hold: true, locale: Locale(identifier: "en-US")))
        voice.useQuietPack = true
        let verifier = Verifier()
        voice.checker = verifier
        voice.handlePressure(.warning)
        #expect(verifier.retired && voice.checker == nil)
        #expect(!voice.canUseQuietPack(hold: true, locale: Locale(identifier: "en-US")))
        voice.handlePressure(.normal)
        #expect(voice.canUseQuietPack(hold: true, locale: Locale(identifier: "en-US")))
    }
    @Test func chosenMicrophoneNeverFallsBackToAnotherDeviceWithTheSameName() {
        let first = SkyDipMicrophoneRoute(id: "usb:1", name: "Headset", device: 34)
        let second = SkyDipMicrophoneRoute(id: "usb:2", name: "Headset", device: 82)
        let moved = SkyDipMicrophoneRoute(id: first.id, name: "Headset", device: 61)
        #expect(SkyDipMicrophoneRoute.resolve("usb:1", in: [second, moved]) == moved)
        #expect(SkyDipMicrophoneRoute.resolve("usb:1", in: [second]) == nil)
        #expect(SkyDipMicrophoneRoute.resolve("usb:1", in: [first, moved]) == nil)
        #expect(SkyDipMicrophoneRoute.resolve("", in: [first]) == nil)
        #expect(SkyDipMicrophoneRoute.resolve("Headset", in: [second]) == nil)
    }
    @Test func finishIncludesOnlySamplesAtOrBeforeKeyUp() {
        let edge = SkyDipHoldBoundary(begin: 10, end: 11)
        #expect(edge.range(frames: 1600, ending: 9.7).isEmpty)
        #expect(edge.range(frames: 1600, ending: 10.03125) == 1100..<1600)
        #expect(edge.range(frames: 1600, ending: 10.8) == 0..<1600)
        #expect(edge.range(frames: 1600, ending: 11.03125) == 0..<1100)
        #expect(edge.range(frames: 1600, ending: 11.2).isEmpty)
        #expect(edge.range(frames: 1600, ending: .nan).isEmpty)
        #expect(edge.range(frames: 1600, ending: .infinity).isEmpty)
        let short = SkyDipHoldBoundary(begin: 10, end: 10.015625)
        #expect(short.range(frames: 1600, ending: 10.03125) == 1100..<1350)
    }

    @Test func radioTailGraceIsBoundedAndSkipsFullyDeliveredOrQuietSpeech() {
        let hold = SkyDipHoldBoundary(begin: 50, end: 51)
        #expect(hold.awaitTail(last: 50.948, quietFrames: 160))
        #expect(!hold.awaitTail(last: 51, quietFrames: 0))
        #expect(!hold.awaitTail(last: 50.9, quietFrames: 4000))
        #expect(!hold.awaitTail(last: 49, quietFrames: 0))
        #expect(!hold.awaitTail(last: nil, quietFrames: 0))
    }

    @MainActor
    private final class Decoder: SkyDipRecognition {
        let report: SkyDipSpeech.Report
        var samples = 0
        var checkpoints = 0
        var finishes = 0
        var cancelled = false
        var accepts = true
        var lastSilentBlock = 0

        init(_ report: @escaping SkyDipSpeech.Report) { self.report = report }
        func append(_ buffer: AVAudioPCMBuffer) -> Bool {
            samples += Int(buffer.frameLength)
            if let audio = buffer.int16ChannelData?[0],
               UnsafeBufferPointer(start: audio, count: Int(buffer.frameLength)).allSatisfy({ $0 == 0 }) {
                lastSilentBlock = Int(buffer.frameLength)
            }
            return accepts
        }
        func checkpoint() { checkpoints += 1 }
        func finish() { finishes += 1 }
        func cancel() { cancelled = true }
    }

    @MainActor
    private final class Replay {
        let speech = SkyDipSpeech()
        var decoders: [Decoder] = []
        var activities = 0
        var partials: [String] = []
        var finals: [String] = []
        var errors: [String] = []
        var levels: [Float] = []

        init(ptt: Bool = false) {
            speech.onText = { [weak self] text, final in
                if final { self?.finals.append(text) }
                else { self?.partials.append(text) }
            }
            speech.onActivity = { [weak self] in self?.activities += 1 }
            speech.onError = { [weak self] in self?.errors.append($0) }
            speech.onLevel = { [weak self] in self?.levels.append($0) }
            start(ptt: ptt)
        }

        func start(ptt: Bool = false, engine: SkyDipSecondPass? = nil) {
            speech.beginReplay(pushToTalk: ptt, engine: engine) { [weak self] report in
                let decoder = Decoder(report)
                self?.decoders.append(decoder)
                return decoder
            }
        }

        func feed(ms: Int, amplitude: Int16 = 0) {
            let block = AVAudioPCMBuffer(pcmFormat: SkyDipSpeechConverter.format, frameCapacity: 160)!
            block.frameLength = 160
            block.int16ChannelData![0].update(repeating: amplitude, count: 160)
            for _ in 0..<(ms / 10) { speech.consume(block) }
        }
    }

    @MainActor private final class Verifier: SkyDipVoiceChecking {
        var requests = [(Int, (String?) -> Void)]()
        var pcm = Data()
        var warmed = false
        var retired = false
        func warm() { warmed = true }
        func retire(immediate: Bool) { retired = immediate }
        func decode(_ pcm: Data, reply: @escaping @MainActor (String?) -> Void) -> Bool {
            self.pcm = pcm
            requests.append((pcm.count, reply))
            return true
        }
    }

    @Test func whisperCheckKeepsQuietOnsetAndOriginalWaveformOnce() throws {
        let r = Replay(ptt: true), verifier = Verifier()
        r.speech.checker = verifier
        r.speech.compareHeld = true
        r.speech.boostQuietSpeech = true
        r.speech.onComparison = { _ in }
        r.feed(ms: 500)
        for _ in 0..<32 { r.feed(ms: 10, amplitude: 930) }
        r.speech.finish()
        let raw = verifier.pcm.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        #expect(raw.count == 820 * 16)
        #expect(raw.prefix(500 * 16).allSatisfy { $0 == 0 })
        #expect(raw.suffix(320 * 16).allSatisfy { $0 == 930 })
        r.speech.stop()
        r.start(ptt: true)
        r.feed(ms: 8020)
        r.feed(ms: 500, amplitude: 1900)
        r.speech.finish()
        #expect(verifier.requests.count == 1) // no truncated second opinion
    }

    @Test func compareKeepsBothFinalsApartAndDoesNotCommitEither() throws {
        let r = Replay(ptt: true), verifier = Verifier()
        r.speech.checker = verifier
        r.speech.compareHeld = true
        var comparisons = [SkyDipSpeechChoice]()
        r.speech.onComparison = { comparisons.append($0) }
        r.feed(ms: 360, amplitude: 1270)
        let decoder = try #require(r.decoders.first)
        decoder.report(.partial("close"))
        r.feed(ms: 210)
        r.feed(ms: 380, amplitude: 1400)
        #expect(verifier.requests.isEmpty)
        r.speech.finish()
        decoder.report(.finished("Clothes crawl"))
        #expect(comparisons.isEmpty && r.finals.isEmpty)
        let last = try #require(verifier.requests.last)
        last.1("Close Chrome.")
        last.1("late")
        let choice = try #require(comparisons.first)
        #expect(comparisons.count == 1 && r.finals.isEmpty)
        #expect(choice.apple == "Clothes crawl" && choice.parakeet == "Close Chrome." && !choice.agree)
        #expect(SkyDipSpeechChoice(apple: "Open Chrome", parakeet: "open Chrome.").agree)
        #expect(!SkyDipSpeechChoice(apple: "Type $10", parakeet: "Type 10").agree)
        #expect(!SkyDipSpeechChoice(apple: "Open Chrome?", parakeet: "Open Chrome").agree)
        #expect(!SkyDipSpeechChoice(apple: "Type This", parakeet: "type this").agree)
        #expect(!SkyDipSpeechChoice(apple: "Next tab", parakeet: nil).agree)
    }

    @Test func continuousWhisperRearmsAndNeverSharesThePreviousUtterance() throws {
        let r = Replay(), check = Verifier()
        r.speech.checker = check
        r.speech.compareContinuous = true
        r.speech.boostQuietSpeech = true
        var pairs = [SkyDipSpeechChoice]()
        r.speech.onComparison = { pairs.append($0) }
        r.start(engine: .qwen)
        r.feed(ms: 600, amplitude: 8)
        #expect(r.activities == 0 && check.requests.isEmpty)
        for (index, phrase) in ["Next tab", "Show windows"].enumerated() {
            let amplitude = Int16(760 + index * 160)
            r.feed(ms: 360, amplitude: amplitude)
            let decoder = try #require(r.decoders.last)
            decoder.report(.partial(phrase))
            r.feed(ms: 680)
            decoder.report(.finished(phrase))
            let result = try #require(check.requests.last)
            #expect(check.requests.count == index + 1 && pairs.count == index)
            let actual = check.pcm.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            #expect(actual.filter { $0 == amplitude }.count == 360 * 16)
            #expect(actual.allSatisfy { $0 <= 8 || $0 == amplitude })
            result.1(phrase)
            #expect(pairs.count == index+1 && pairs.last?.apple == phrase)
        }
        #expect(r.errors.isEmpty && r.finals.isEmpty && r.activities == 2)
        r.speech.stop()
    }

    @Test func continuousCheckStopsWhenUserStartsCorrecting() throws {
        let r = Replay(), check = Verifier()
        r.speech.checker = check
        r.speech.compareContinuous = true
        var pairs = [SkyDipSpeechChoice]()
        r.speech.onComparison = { pairs.append($0) }
        r.start(engine: .qwen)
        r.feed(ms: 310, amplitude: 950)
        r.feed(ms: 200)
        let old = try #require(check.requests.first)
        r.feed(ms: 430, amplitude: 1400)
        old.1("Next tab")
        #expect(pairs.isEmpty)
        r.feed(ms: 500)
        let decoder = try #require(r.decoders.last)
        decoder.report(.finished("Previous tab"))
        #expect(check.requests.count == 2)
        let second = try #require(check.requests.last)
        second.1("Previous tab")
        #expect(pairs.count == 1 && pairs.first?.second == "Previous tab")
        r.speech.stop()
    }

    @Test func quietTieBreakUsesCapturedAudioOnlyOnceAndIgnoresLateResults() throws {
        for cancel in [false, true] {
            let r = Replay(ptt: true), quiet = Verifier(), alternate = Verifier()
            r.speech.checker = quiet
            r.speech.navigationChecker = alternate
            r.speech.compareHeld = true
            var comparisons = [SkyDipSpeechChoice]()
            r.speech.onComparison = { comparisons.append($0) }
            r.start(ptt: true, engine: .qwen)
            r.feed(ms: 400, amplitude: 1640)
            let decoder = try #require(r.decoders.last)
            r.speech.finish()
            decoder.report(.finished("Next app"))
            let second = try #require(quiet.requests.last)
            second.1("Next tab.")
            #expect(comparisons.isEmpty && alternate.requests.count == 1 && alternate.pcm == quiet.pcm)
            let decide = try #require(alternate.requests.first)
            if cancel { r.speech.stop() }
            decide.1("Next tab")
            decide.1("Next app")
            #expect(comparisons.count == (cancel ? 0 : 1))
            if !cancel { #expect(comparisons.first?.navigationWinner == "Next tab.") }
            #expect(r.finals.isEmpty)
        }
    }

    @Test func coldWhisperGetsStartupTimeWithoutHoldingOrdinarySpeech() {
        #expect(SkyDipSpeech.checkWait(engine: .qwen, comparing: true, warm: false) == 3500)
        #expect(SkyDipSpeech.checkWait(engine: .qwen, comparing: true, warm: true) == 2200)
        #expect(SkyDipSpeech.checkWait(engine: .parakeet, comparing: true, warm: false) == 950)
        #expect(SkyDipSpeech.checkWait(engine: .parakeet, comparing: false, warm: false) == 125)
    }

    @Test func onlySimpleEquivalentActionsCanSkipAWhisperChoice() {
        for (first, other) in [("Switch to the next tab.", "Next tab"),
                               ("Previous tab", "Go to the previous tab"),
                               ("Open Google Chrome", "open Chrome."),
                               ("Launch Safari", "Open Safari")] {
            #expect(SkyDipSpeechChoice(apple: first, second: other, engine: .qwen).agree)
        }
        for (first, other) in [("Open Safari actually Chrome", "Open Chrome"),
                               ("Open Chrome?", "Open Chrome"), ("Next tab", "Next time"),
                               ("Don't open Chrome", "Open Chrome"), ("Open Chrome then focus", "Open Chrome"),
                               ("Close Chrome", "close Chrome."), ("Type Hello", "type hello"),
                               ("Scroll down 2", "scroll down two"), ("Go back", "Go forward"),
                               ("Open an app", "Open Chrome"), ("Next tab", "Previous tab"),
                               ("Click OK", "click OK."), ("Select Pat", "Select Pam")] {
            #expect(!SkyDipSpeechChoice(apple: first, second: other, engine: .qwen).agree)
        }
    }

    @Test func comparingEmptyAppleSpeechCanRecoverWithoutActingAndCancelLateReplies() throws {
        let r = Replay(ptt: true), verifier = Verifier()
        r.speech.checker = verifier
        r.speech.compareHeld = true
        var choices = [SkyDipSpeechChoice]()
        r.speech.onComparison = { choices.append($0) }
        for cancel in [true, false] {
            r.start(ptt: true)
            r.feed(ms: 320, amplitude: 1630)
            let decoder = try #require(r.decoders.last)
            r.speech.finish()
            decoder.report(.finished(""))
            if cancel { r.speech.stop() }
            try #require(verifier.requests.last).1("Next tab")
            #expect(choices.count == (cancel ? 0 : 1))
        }
        #expect(choices.first?.parakeet == "Next tab" && r.finals.isEmpty)
    }

    @Test func twoRecognizersAgreeOnTheWholeRequest() {
        func check(_ a: String, _ b: String) -> String { SkyDipSpeech.verified(a, by: b) }
        #expect(check("Next time", "Next tab.") == "Next tab.")
        #expect(check("Can you go to the previous time?", "Can you go to the previous tab?") == "Can you go to the previous tab?")
        #expect(check("Open a new time", "Open a new tab.") == "Open a new tab.")
        #expect(check("Tied the word open Chrome", "Type the words open Chrome.") == "Type the words open Chrome")
        #expect(check("Type the woods open Chrome", "Type the words open Chrome.") == "Type the words open Chrome")
        #expect(check("Type the wood Keep the draft", "Type the word keep the draft.") == "Type the word Keep the draft")
        #expect(check("Type the woods ACME-17, ASAP!", "Type the words acme 17 asap.") == "Type the words ACME-17, ASAP!")
        for (first, second) in [
            ("Next time", "Switch to the next tab."),
            ("Type the woods on the hill", "Open Chrome"),
            ("Type the woods maple", "Type the words maple leaves"),
            ("Type the woods maple", "Type the words apple"),
            ("Type the woods disappear", "Type the woods disappear"),
            ("Next time?", "Next tab"), ("Don't open a new time", "Don't open a new tab"),
            ("Open a new time", "Open a new tab and click OK"),
            ("Tied the word open Chrome", "Type the words close Chrome"),
            ("Open a new time", "Close this tab"), ("Close this tag.", "Close this tab."),
            ("Next time", "Next time"), ("Tied the word open Chrome", "Open Chrome"),
            ("", "Open Chrome"), ("“Next time”", "Next tab"),
            ("Next time", "Next tab 2"), ("Okay, next time", "Okay, next tab")
        ] { #expect(check(first, second) == first) }
    }

    @Test func speculativeDecodeWaitsForFinalAndDiscardsResumedSpeech() throws {
        let r = Replay()
        let verifier = Verifier()
        r.speech.checker = verifier
        r.start()
        #expect(verifier.warmed)
        r.feed(ms: 200)
        r.feed(ms: 500, amplitude: 1200)
        let d = try #require(r.decoders.first)
        d.report(.partial("Next time"))
        r.feed(ms: 150)
        let first = try #require(verifier.requests.first)
        #expect(first.0 >= (200 + 500) * 32)
        r.feed(ms: 150, amplitude: 1200)
        first.1("Next tab")
        #expect(r.finals.isEmpty)
        r.feed(ms: 460)
        let last = try #require(verifier.requests.last)
        #expect(last.0 > first.0)
        last.1("Next time actually.")
        #expect(r.finals.isEmpty)
        d.report(.finished("Next time"))
        #expect(r.finals == ["Next time"])
    }

    @Test func releaseFlushesTheFinalConsonantWithoutWaitingForMoreAudio() throws {
        for tail in [0, 100, 240] {
            let r = Replay(ptt: true)
            let verifier = Verifier()
            r.speech.checker = verifier
            r.feed(ms: 450, amplitude: 1200)
            r.feed(ms: tail)
            let d = try #require(r.decoders.first)
            let before = d.samples
            r.speech.finish()
            r.speech.finish()
            #expect(d.samples == before + max(160 - tail, 0) * 16)
            if tail < 160 { #expect(d.lastSilentBlock == (160 - tail) * 16) }
            #expect(d.finishes == 1)
            #expect((verifier.requests.first?.0 ?? Int.max) <= before * 2)
            d.report(.finished("Open a new tab"))
            #expect(r.finals == ["Open a new tab"])
        }
    }

    @Test func heldCommandUsesOnlyCommittedSpeech() throws {
        let r = Replay(ptt: true)
        let verifier = Verifier()
        r.speech.checker = verifier
        r.feed(ms: 450, amplitude: 1200)
        let d = try #require(r.decoders.first)
        r.speech.finish()
        d.report(.finished("Next time"))
        #expect(r.finals.isEmpty)
        let first = try #require(verifier.requests.first)
        first.1("Next tab")
        #expect(r.finals == ["Next tab"])
        first.1("Close this tab")
        #expect(r.finals == ["Next tab"])
    }

    @Test func lateVoiceResultAfterMuteCannotExecute() throws {
        let r = Replay()
        let verifier = Verifier()
        r.speech.checker = verifier
        r.feed(ms: 450, amplitude: 1200)
        let d = try #require(r.decoders.first)
        r.feed(ms: 460)
        d.report(.finished("Next time"))
        r.speech.stop()
        let first = try #require(verifier.requests.first)
        first.1("Next tab")
        #expect(r.finals.isEmpty)
    }

    @Test func confirmedCommandNeverWaitsOnSecondPass() throws {
        let r = Replay()
        let verifier = Verifier()
        r.speech.checker = verifier
        r.feed(ms: 400, amplitude: 1200)
        let d = try #require(r.decoders.first)
        d.report(.partial("Next tab"))
        r.feed(ms: 160)
        d.report(.finished("Next tab"))
        #expect(verifier.requests.isEmpty)
        #expect(r.finals == ["Next tab"])
    }

    @Test func twoDecodersCanEndAnUncertainTabPhraseWithoutExecutingIt() throws {
        let r = Replay()
        let verifier = Verifier()
        r.speech.checker = verifier
        r.feed(ms: 600, amplitude: 1500)
        let d = try #require(r.decoders.first)
        d.report(.partial("Switch to the next time"))
        r.feed(ms: 140)
        let first = try #require(verifier.requests.first)
        first.1("Switch to the next tab.")
        r.feed(ms: 90)
        #expect(r.finals.isEmpty && d.finishes == 0)
        r.feed(ms: 20)
        #expect(r.finals.isEmpty && d.finishes == 1)
        d.report(.finished("Switch to the next time"))
        #expect(r.finals == ["Switch to the next tab."])
    }

    @Test func independentGuessCannotShortenAContradictoryOrHeldRequest() throws {
        for held in [false, true] {
            let r = Replay(ptt: held)
            let verifier = Verifier()
            r.speech.checker = verifier
            r.feed(ms: 550, amplitude: 1500)
            let d = try #require(r.decoders.first)
            d.report(.partial("Next time"))
            r.feed(ms: 150)
            let first = try #require(verifier.requests.first)
            first.1(held ? "Next tab." : "Previous tab.")
            r.feed(ms: 160)
            #expect(d.finishes == 0 && r.finals.isEmpty)
            r.feed(ms: 200, amplitude: 1500)
            d.report(.partial("Next time can we meet"))
            r.feed(ms: 300)
            #expect(d.finishes == 0 && r.finals.isEmpty)
        }
    }

    @Test func quietPreRollAndImmediateOnset() throws {
        let r = Replay()
        r.feed(ms: 1000, amplitude: 40)
        r.feed(ms: 10, amplitude: 9000)
        r.feed(ms: 1000)
        #expect(r.decoders.isEmpty)
        #expect(r.activities == 0)
        r.feed(ms: 20, amplitude: 5000)
        #expect(r.activities == 1)
        let decoder = try #require(r.decoders.first)
        #expect(decoder.samples == 5120)
        r.feed(ms: 100, amplitude: 5000)
        #expect(decoder.samples == 6720)
        #expect(r.activities == 1)
        #expect(r.levels.contains(1))
        #expect(r.levels.allSatisfy { (0...1).contains($0) })
    }

    @Test func closedCommandWaitsForRealFinal() throws {
        let r = Replay()
        r.feed(ms: 300, amplitude: 800)
        let d = try #require(r.decoders.first)
        d.report(.partial("Next tab."))
        d.report(.partial("Next tab."))
        r.feed(ms: 150)
        #expect(d.finishes == 0)
        r.feed(ms: 10)
        #expect(d.finishes == 1)
        #expect(r.partials == ["Next tab."])
        #expect(r.finals.isEmpty)
        d.report(.finished(" Previous tab. "))
        d.report(.finished("Next tab."))
        d.report(.failed("late"))
        #expect(r.finals == ["Previous tab."])
        #expect(r.errors.isEmpty)
        r.feed(ms: 100, amplitude: 800)
        #expect(r.activities == 2)
        #expect(r.decoders.count == 2)
    }

    @Test func partialWordAtEndpoint() throws {
        let r = Replay()
        r.feed(ms: 300, amplitude: 1500)
        let d = try #require(r.decoders.first)
        d.report(.partial("Next"))
        r.feed(ms: 220)
        #expect(d.checkpoints == 1)
        #expect(d.finishes == 0)
        d.report(.partial("Next tab"))
        #expect(d.finishes == 1)
        #expect(r.finals.isEmpty)
    }

    @Test func correctionRetainsBothSegmentsAndResetsSilence() throws {
        let r = Replay()
        r.feed(ms: 300, amplitude: 1200)
        let d = try #require(r.decoders.first)
        d.report(.partial("Open Chrome"))
        r.feed(ms: 310)
        #expect(d.finishes == 0)
        r.feed(ms: 500, amplitude: 2300)
        d.report(.partial("Open Chrome, actually"))
        r.feed(ms: 440)
        #expect(d.finishes == 0)
        r.feed(ms: 10)
        #expect(d.finishes == 1)
        d.report(.finished("Open Chrome, actually Safari."))
        #expect(r.finals.map(SkyDipCommand.parse) == [.openApp("com.apple.Safari")])
        #expect(r.activities == 1)
    }

    @Test func scrollWaitsForItsCount() throws {
        let r = Replay()
        r.feed(ms: 250, amplitude: 1500)
        let d = try #require(r.decoders.first)
        d.report(.partial("Scroll down"))
        r.feed(ms: 200)
        #expect(d.finishes == 0)
        r.feed(ms: 100, amplitude: 1500)
        d.report(.partial("Scroll down twice"))
        r.feed(ms: 160)
        #expect(d.finishes == 1)
        d.report(.finished("Scroll down twice."))
        #expect(r.finals.map(SkyDipCommand.parse) == [.scroll(2)])
    }

    @Test func unexpectedDecoderEndCannotExecuteAnIncompleteCommand() throws {
        let r = Replay(ptt: true)
        r.feed(ms: 200, amplitude: 1500)
        let d = try #require(r.decoders.first)
        d.report(.finished("Open Chrome"))
        r.speech.finish()
        #expect(d.cancelled)
        #expect(r.errors.count == 1)
        #expect(r.finals.isEmpty)
    }

    @Test func releasePTTOnceAndIgnoreEmptyPress() throws {
        let r = Replay(ptt: true)
        r.speech.finish()
        r.feed(ms: 200, amplitude: 1000)
        #expect(r.decoders.isEmpty)
        r.start(ptt: true)
        r.feed(ms: 200, amplitude: 1000)
        let d = try #require(r.decoders.first)
        d.report(.partial("Next tab"))
        r.feed(ms: 1200)
        #expect(d.finishes == 0)
        #expect(d.checkpoints == 0)
        r.speech.finish()
        r.speech.finish()
        #expect(d.finishes == 1)
        d.report(.finished("Next tab"))
        r.feed(ms: 300, amplitude: 1200)
        #expect(r.finals == ["Next tab"])
        #expect(r.decoders.count == 1)
    }

    @Test func emptySpeechEndsObservationWithoutDispatchingACommand() throws {
        let r = Replay(ptt: true)
        var empty = 0
        r.speech.onEmptyUtterance = { empty += 1 }
        r.speech.finish()
        r.speech.finish()
        #expect(empty == 1)
        r.start()
        r.feed(ms: 120, amplitude: 1400)
        r.feed(ms: 450)
        let decoder = try #require(r.decoders.first)
        decoder.report(.finished(""))
        decoder.report(.finished(""))
        #expect(empty == 2)
        #expect(r.finals.isEmpty)
        r.feed(ms: 120, amplitude: 1400)
        #expect(r.activities == 2)
        r.speech.stop()
        #expect(empty == 2)
    }

    @Test func escapeAndNewSessionRejectPendingCallbacks() throws {
        let r = Replay(ptt: true)
        r.feed(ms: 200, amplitude: 1000)
        let d = try #require(r.decoders.first)
        r.speech.finish()
        r.speech.stop()
        #expect(d.cancelled)
        r.start()
        r.feed(ms: 200, amplitude: 1000)
        d.report(.partial("Old"))
        d.report(.finished("Old"))
        d.report(.failed("Old"))
        #expect(r.partials.isEmpty && r.finals.isEmpty && r.errors.isEmpty)
        #expect(r.activities == 2)
    }

    @Test func bargeInInvalidatesFinalInFlight() throws {
        let r = Replay()
        r.feed(ms: 250, amplitude: 1000)
        let d = try #require(r.decoders.first)
        d.report(.partial("Next tab"))
        r.feed(ms: 180)
        r.feed(ms: 100, amplitude: 1000)
        #expect(d.cancelled)
        d.report(.finished("Next tab"))
        #expect(r.finals.isEmpty)
        #expect(r.activities == 2)
    }

    @Test func stopFromActivityCallbackDoesNotRearm() {
        let r = Replay()
        r.speech.onActivity = { [weak speech = r.speech] in speech?.stop() }
        r.feed(ms: 100, amplitude: 2000)
        #expect(r.decoders.isEmpty)
        #expect(r.errors.isEmpty)
    }

    @Test func emptyFinalClearsPartialAndOverrunFailsClosed() throws {
        let r = Replay()
        r.feed(ms: 300, amplitude: 1000)
        let first = try #require(r.decoders.first)
        first.report(.partial("Next tab"))
        r.feed(ms: 160)
        first.report(.finished(" "))
        #expect(r.partials == ["Next tab", ""])
        #expect(r.finals.isEmpty)
        r.feed(ms: 200, amplitude: 1000)
        let second = try #require(r.decoders.last)
        second.accepts = false
        r.feed(ms: 100, amplitude: 1000)
        second.report(.finished("Next tab"))
        #expect(second.cancelled)
        #expect(r.errors.count == 1)
        #expect(r.finals.isEmpty)
    }

    @Test func timestampsUseTheAudioClockAndRejectOldDecoders() throws {
        let r = Replay()
        var times: [Double] = []
        r.speech.onReference = { times.append($0) }
        let audio = try #require(AVAudioPCMBuffer(pcmFormat: SkyDipSpeechConverter.format, frameCapacity: 320))
        audio.frameLength = 320
        audio.int16ChannelData![0].update(repeating: 2400, count: 320)
        r.speech.consume(audio, blockEnd: 1.02)
        let decoder = try #require(r.decoders.first)
        decoder.report(.reference(0.01))
        decoder.report(.reference(.nan))
        decoder.report(.reference(-20))
        r.speech.stop()
        decoder.report(.reference(0.02))
        #expect(times == [1.01])
        #expect(SkyDipSpeechTranscript.refersToPointer(" That,"))
        #expect(!SkyDipSpeechTranscript.refersToPointer("thatched"))
    }

    @Test func transcriptReplacesVolatileTimeRanges() {
        var t = SkyDipSpeechTranscript()
        let first = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1))
        let next = CMTimeRange(start: first.end, duration: first.duration)
        t.update(range: first, text: "Open Cr", final: false)
        t.update(range: first, text: "Open Chrome", final: true)
        t.update(range: first, text: "late partial", final: false)
        t.update(range: next, text: " actually", final: false)
        #expect(t.preview == "Open Chrome actually")
        #expect(t.final.isEmpty)
        t.update(range: next, text: " actually Safari.", final: true)
        t.update(range: next, text: " actually Safari.", final: true)
        #expect(t.final == "Open Chrome actually Safari.")
        t.update(range: CMTimeRange(start: .zero, end: next.end), text: "Open Safari.", final: true)
        #expect(t.final == "Open Safari.")
    }

    @Test func converterPreservesStreamingDurationAndAdaptsToNewRates() throws {
        let converter = SkyDipSpeechConverter()
        for rate in [44_100, 48_000, 22_050, 16_000] {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1))
            let source = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate / 50)))
            source.frameLength = source.frameCapacity
            source.floatChannelData![0].update(repeating: 0.15, count: Int(source.frameLength))
            var total = 0
            for _ in 0..<50 {
                let converted = try #require(try converter.convert(source))
                #expect(converted.format == SkyDipSpeechConverter.format)
                total += Int(converted.frameLength)
                #expect(converted.int16ChannelData![0][Int(converted.frameLength) - 1] > 3000)
            }
            #expect(abs(total - 16_000) <= 32)
        }
    }

    @Test func converterCapturesSpeechOnSecondChannel() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let source = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960))
        source.frameLength = 960
        source.floatChannelData![0].update(repeating: 0, count: 960)
        source.floatChannelData![1].update(repeating: 0.2, count: 960)
        let output = try #require(try SkyDipSpeechConverter().convert(source))
        #expect(output.int16ChannelData![0][Int(output.frameLength) - 1] > 2000)
    }
}
