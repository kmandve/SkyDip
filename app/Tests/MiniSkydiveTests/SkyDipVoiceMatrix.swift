import AppKit
import AVFoundation
import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

/// Real-time replay through the microphone converter, speech gate, recognizer
/// and committed-intent parser. Never opens a device or dispatches an event.
@MainActor @Suite(.serialized)
struct SkyDipVoiceMatrix {
    static nonisolated let enabled = ProcessInfo.processInfo.environment["SKYDIP_VOICE_MATRIX"] == "1"

    /// Only constructed for file replay. Neither the application nor a real
    /// microphone can enable transcript logging through these test flags.
    @MainActor private final class Trace: SkyDipVoiceChecking {
        let pack: SkyDipVoicePack
        let key: String
        init(_ pack: SkyDipVoicePack, _ key: String) { self.pack = pack; self.key = key }
        func warm() { pack.warm() }
        func retire(immediate: Bool) { pack.retire(immediate: immediate) }
        func decode(_ pcm: Data, reply: @escaping @MainActor (String?) -> Void) -> Bool {
            let start = ContinuousClock.now
            let length = pcm.count / 32
            let sent = pack.decode(pcm) { [key] text in
                let d = start.duration(to: .now).components
                let ms = Int(Double(d.seconds) * 1000 + Double(d.attoseconds) / 1e15)
                print("OFFLINE \(key) length_ms=\(length) decode_ms=\(ms) text=\(text ?? "-")")
                reply(text)
            }
            if !sent { print("OFFLINE \(key) busy") }
            return sent
        }
    }

    @Test(.enabled(if: enabled))
    func phrases() async throws {
        let env = ProcessInfo.processInfo.environment
        let engine = env["SKYDIP_MATRIX_ENGINE"] ?? "auto"
        let dictation: Bool? = engine == "auto" ? nil : engine != "speech"
        let locale = Locale(identifier: env["SKYDIP_MATRIX_LOCALE"] ?? "en-US")
        let factory = try #require(await SkyDipSpeech.installedAnalyzer(locale: locale, name: "Keiran Bell",
                                     dictation: dictation, shortForm: engine == "short"))
        var cases = ["Open Chrome", "Close Chrome", "Click on the profile with my name on it",
                     "Click the profile for Keiran Bell", "Switch to the next tab", "Don't open Chrome",
                     "Can you open Google Chrome please", "Open Chrome then close Chrome"]
        if env["SKYDIP_EXTENDED_SPEECH"] == "1" {
            cases += ["Can you go to the previous tab", "Open a new tab", "Scroll down twice",
                      "Could you bring Safari to the front", "Click on the settings button", "Do not close this tab",
                      "Type the words open Chrome", "Please switch to Finder", "Close this window",
                      "Can you open Chrome and click on the profile with my name on it", "Stop", "Next tab"]
        }
        if env["SKYDIP_EXTENDED_SPEECH"] == "1", env["SKYDIP_CONTROL_SPEECH"] == "1" {
            cases += ["Next time", "Previous time", "How do I open Chrome", "Never close the window",
                      "Can we try this next time", "You said click on my profile"]
        }
        let verifier = try Self.voicePack()
        defer { verifier?.retire(immediate: true) }
        let voices = env["SKYDIP_MATRIX_EXTRA"] == "1"
            ? ["Moira", "Aman", "Tara"] : ["Samantha", "Daniel", "Karen", "Rishi", "Tessa"]
        let rate = Int(env["SKYDIP_MATRIX_RATE"] ?? "184") ?? 184
        try #require((120...265).contains(rate))
        if let speaker = env["SKYDIP_MATRIX_SPEAKER"] { try #require(voices.contains(speaker)) }
        for voice in voices {
            if let speaker = env["SKYDIP_MATRIX_SPEAKER"], speaker != voice { continue }
            for (index, phrase) in cases.enumerated() {
                if env["SKYDIP_MATRIX_FOCUS"] == "1", ![4, 8, 9, 14, 19, 20, 21, 24].contains(index) { continue }
                let source: SkyDipVoiceChecking?
                if let verifier, env["SKYDIP_MATRIX_TRACE"] == "1" { source = Trace(verifier, "\(voice) \(index)") }
                else { source = verifier }
                let replay = try await Self.recognize(voice: voice, phrase: phrase, factory: factory,
                                                      hold: env["SKYDIP_MATRIX_HOLD"] == "1", rate: rate, verifier: source,
                                                      attenuation: env["SKYDIP_QUIET"] == "1" ? 0.01 : 1,
                                                      boost: env["SKYDIP_BOOST"] == "1")
                let text = replay.transcripts.joined(separator: " / ")
                let exact = Self.normalize(text) == Self.normalize(phrase)
                let canonical = SkyDipIntent.canonical(text)
                let parsed = SkyDipCommand.parse(canonical)
                let steps = try? SkyDipStep.steps(canonical)
                let actionable: Bool
                switch (index, parsed) {
                case (0, .openApp("com.google.Chrome")), (6, .openApp("com.google.Chrome")),
                     (1, .closeWindow("com.google.Chrome")), (4, .nextTab), (5, .blocked): actionable = true
                case (2, _): actionable = steps == [.profile(.owner)]
                case (3, _):
                    if case .profile(let name) = steps?.first {
                        actionable = try SkyDipIdentity(name: "Keiran Bell").index(for: name, among: ["Alex Parker", "Keiran Bell"]) == 1
                    } else { actionable = false }
                case (7, _): actionable = steps == [.switchTo("com.google.Chrome"), .key(.closeWindow("com.google.Chrome"))]
                case (8, .previousTab), (9, .newTab), (10, .scroll(2)), (11, .openApp("com.apple.Safari")),
                     (13, .blocked), (15, .openApp("com.apple.finder")), (16, .closeWindow(nil)),
                     (18, .stop), (19, .nextTab): actionable = true
                case (12, _):
                    let button = SkyDipCandidate(label: "Settings", role: "AXButton", bounds: .zero)
                    actionable = canonical.lowercased().hasPrefix("click ") &&
                        SkyDipIntent.matches(String(canonical.dropFirst(6)), in: [button]) == [button]
                case (14, .draft(let draft)): actionable = Self.normalize(draft) == "open chrome"
                case (17, _): actionable = (try? SkyDipIntent.plan(text)) == [.switchTo("com.google.Chrome"), .profile(.owner)]
                case (20..., _):
                    let plan = try? SkyDipIntent.plan(text)
                    if case .blocked = parsed { actionable = true }
                    else { actionable = parsed == nil && plan == nil && !canonical.lowercased().hasPrefix("click ") }
                default: actionable = false
                }
                let one = replay.transcripts.count == 1
                print("VOICE \(voice) \(index) exact=\(one && exact) local=\(one && actionable) ms=\(replay.ms) segments=\(replay.transcripts.count) transcript=\(text)")
                #expect(replay.transcripts.count == 1)
            }
        }
    }

    static func normalize(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !$0.isLetter && $0 != "'" }.joined(separator: " ")
    }

    static func voicePack() throws -> SkyDipVoicePack? {
        guard let root = ProcessInfo.processInfo.environment["SKYDIP_MATRIX_VOICE_ROOT"] else { return nil }
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/skydip_voice.py")
        let pack: SkyDipVoicePack = try #require(SkyDipVoicePack(root: URL(fileURLWithPath: root), script: script))
        return pack
    }

    static func recognize(voice: String, phrase: String, factory: @escaping SkyDipSpeech.Factory,
                          hold: Bool = false, rate: Int = 184,
                          desk: Desk? = nil, verifier: SkyDipVoiceChecking? = nil, attenuation: Float = 1,
                          boost: Bool = false) async throws -> (transcripts: [String], ms: Int, lastSample: ContinuousClock.Instant) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".aiff")
        defer { try? FileManager.default.removeItem(at: url) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", url.path, "-v", voice, "-r", String(rate), phrase]
        try say.run()
        say.waitUntilExit()
        try #require(say.terminationStatus == 0)
        let file = try AVAudioFile(forReading: url)
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: pcm)
        let samples = try #require(pcm.floatChannelData?[0])
        let end = try #require((0..<Int(pcm.frameLength)).last { abs(samples[$0]) > 0.005 })
        let hz = pcm.format.sampleRate
        let step = Int(hz * 0.020)
        let block = try #require(AVAudioPCMBuffer(pcmFormat: pcm.format, frameCapacity: AVAudioFrameCount(step)))
        block.frameLength = block.frameCapacity
        let dst = try #require(block.floatChannelData?[0])
        let speech = desk?.voice ?? SkyDipSpeech()
        speech.boostQuietSpeech = boost
        speech.checker = verifier
        let converter = SkyDipSpeechConverter()
        var finals = [String](), errors = [String]()
        var ms = -1
        speech.beginReplay(pushToTalk: hold, factory: factory)
        defer { speech.stop() }
        let start = ContinuousClock.now
        let lastSample = start.advanced(by: .seconds(0.28 + Double(end+1) / hz))
        if let desk {
            desk.listening = true
            desk.pushing = hold
            desk.connect()
        }
        let applicationHandler = speech.onText
        speech.onError = { errors.append($0) }
        speech.onText = { text, final in
            applicationHandler?(text, final)
            if final {
                finals.append(text)
                let d = lastSample.duration(to: .now).components
                ms = Int(Double(d.seconds) * 1000 + Double(d.attoseconds) / 1e15)
            }
        }
        var released = false
        for i in stride(from: -14 * step, through: end + Int(1.4 * hz), by: step) {
            dst.update(repeating: 0, count: step)
            if i >= 0, i < pcm.frameLength {
                let n = min(step, Int(pcm.frameLength) - i)
                dst.update(from: samples + i, count: n)
                if attenuation < 1 { for j in 0..<n { dst[j] *= attenuation } }
            }
            try await Task.sleep(until: start.advanced(by: .seconds(0.28 + Double(i+step) / hz)), clock: .continuous)
            if !released, let audio = try converter.convert(block) { speech.consume(audio) }
            if hold, !released, i >= end {
                released = true
                if let desk { desk.finishHold() }
                else { speech.finish() }
            }
            if !errors.isEmpty || (!finals.isEmpty && i > end + Int(0.52 * hz)) { break }
        }
        #expect(errors.isEmpty)
        return (finals, ms, lastSample)
    }
}
