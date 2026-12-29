import AppKit
import CoreAudio
import Foundation
import MiniSkydiveKit

/// A read-only preview of the committed intent. Uses the same normalizer,
/// safety rules, command parser and task parser as Desk.run. No references
/// to input executors, observation services, model clients or Keychain.
struct VoiceReadback {
    enum Kind: String, Codable { case command, dictation, plan, clarify, answer, refusal, protectedAction, reasoning, stop }
    let kind: Kind
    let title: String

    @MainActor init(_ raw: String) {
        let text = SkyDipIntent.canonical(raw)
        let simple = SkyDipCommand.parse(text)
        let lower = text.lowercased()
        if let hint = SkyDipSpeech.suggestedTab(for: text) {
            kind = .clarify; title = "Ask if you meant “\(hint)”"
        } else if AnswerRequest.explanation(text) {
            kind = .answer; title = "Explain without acting"
        } else if case .blocked = simple {
            kind = .refusal; title = "Leave things as they are"
        } else if simple == nil && GuardedRequest.parse(text) != nil {
            kind = .protectedAction; title = "Ask for physical confirmation"
        } else if let simple, !lower.contains(" then "), !SkyDipIntent.complexSearch(lower) {
            switch simple {
            case .draft(let literal): kind = .dictation; title = "Type “\(literal)”"
            case .pause, .stop: kind = .stop; title = "Stop listening"
            default: kind = .command; title = Self.name(simple)
            }
        } else if let steps = try? SkyDipIntent.plan(text), !steps.isEmpty {
            kind = .plan
            title = steps.prefix(4).map { step in
                switch step {
                case .switchTo(let app): return "Open \(Self.app(app))"
                case .key(let key): return Self.name(key)
                case .profile: return "Choose the profile"
                case .press(let label): return "Click \(label)"
                case .see(let label): return "Show \(label)"
                case .fill, .replace, .copyField: return "Review the field"
                case .email, .link: return "Find a message or link"
                case .atPointer, .at, .namedGesture: return "Use the pointer"
                case .waitUntil: return "Wait"
                case .consult, .goal: return "Reason about the request"
                case .insertResult: return "Review the answer"
                }
            }.joined(separator: "  →  ")
        } else if let simple {
            kind = .command; title = Self.name(simple)
        } else {
            kind = .reasoning; title = "Ask for interpretation"
        }
    }

    private static func app(_ bundle: String) -> String {
        switch bundle {
        case "com.apple.finder": return "Finder"
        case "com.apple.mail": return "Mail"
        case "com.apple.iCal": return "Calendar"
        default: return bundle.components(separatedBy: ".").last ?? "app"
        }
    }

    private static func name(_ command: SkyDipCommand) -> String {
        switch command {
        case .nextTab: return "Next tab"
        case .previousTab: return "Previous tab"
        case .newTab: return "New tab"
        case .selectTab: return "Select a tab"
        case .closeTab: return "Close this tab"
        case .windows, .raiseWindow: return "Switch windows"
        case .openApp(let id): return "Open \(app(id))"
        case .closeWindow(let id): return "Close " + (id.map(Self.app) ?? "this window")
        case .quitApp(let id): return "Quit \(app(id))"
        case .scroll(let count): return "Scroll \(count > 0 ? "down" : "up") × \(abs(count))"
        case .find: return "Find on this page"
        case .browserBack: return "Go back"
        case .browserForward: return "Go forward"
        case .web: return "Open a web page"
        case .calculate: return "Calculate"
        default: return "Use a desktop control"
        }
    }
}

enum MicrophoneRoute {
    /// Read only the system input. This does not open the device, select
    /// another microphone or change the user's headphone output.
    static func name() -> String {
        var id = AudioDeviceID(kAudioObjectUnknown)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return "No microphone selected" }
        address.mSelector = kAudioObjectPropertyName
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout.size(ofValue: name))
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr,
              let name else { return "Mac sound input" }
        return name.takeRetainedValue() as String
    }
}

@MainActor
final class VoicePractice: ObservableObject {
    enum Mode: String, Codable { case held, handsFree, ambient, samples }
    enum Score: String, Codable { case right, wrong, missed }
    struct Row: Codable {
        let mode: Mode
        let correct: Score
        let challenge: Bool
        let quiet: Bool
        let pack: Bool
        let retried: Bool
        let apple, parakeet: Bool?
        let route: VoiceReadback.Kind?
        let goal: Int
        let releaseToFinalMS: Int?
        let voiceEndToFinalMS: Int?
    }

    @Published var mode: Mode = .held
    @Published var challenge = false
    @Published private(set) var samples = [VoiceSample]()
    @Published private(set) var savedBatches = 0
    let sampleStore = VoiceSampleStore()
    @Published private(set) var active = false
    @Published private(set) var ready = false
    @Published private(set) var finishing = false
    @Published private(set) var device: String
    @Published private(set) var level: Float = 0
    @Published private(set) var preview = ""
    @Published private(set) var outcome: VoiceReadback?
    @Published private(set) var pair: SkyDipSpeechChoice?
    @Published private(set) var note = ""
    @Published private(set) var rows = [Row]()
    @Published private(set) var index = 0
    @Published private(set) var attempts = 0
    @Published private(set) var retries = 0
    @Published private(set) var skipped = 0
    private var repeatingGoal = false
    @Published private(set) var protectedAttempts = 0
    @Published private(set) var interpretations = 0
    @Published private(set) var observationSeconds = 0
    @Published private(set) var unrated = false
    private var release: TimeInterval?
    private var lastVoice: TimeInterval?
    private var ended: TimeInterval?
    private var armedAt: TimeInterval?
    private var elapsed: TimeInterval = 0
    private var timer: Task<Void, Never>?
    private let engine: SkyDipSpeech
    private var held = true
    private var usedPack = false
    private var usedBoost = false
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(_ engine: SkyDipSpeech, device: String = MicrophoneRoute.name()) {
        self.engine = engine
        self.device = device
    }

    static let goals = [
        "Bring Chrome to the front.", "Close the Chrome window.", "Move one tab to the right.",
        "Choose the Chrome profile with your name.", "Switch to another open window.",
        "Ask how to open an app, without opening it.", "Scroll down two steps.",
        "Dictate a short sentence that contains an app command.",
        "Start asking for a new tab, then change your mind mid-sentence.",
        "Compare two options and ignore a free trial.", "Ask to see the nearest button without pressing it.",
        "Ask SkyDip to open a browser and choose your profile in one go."
    ]

    var goal: String { Self.goals[index % Self.goals.count] }

    func updateBatches() {
        do { savedBatches = try sampleStore.saved().count }
        catch { note = "Check access to the VoiceSamples folder." }
    }

    func retake() {
        guard !active, mode == .samples, !samples.isEmpty else { return }
        samples.removeLast()
        note = "Last take discarded."
    }

    func saveSamples() {
        guard !active, mode == .samples, !samples.isEmpty else { return }
        do {
            let n = samples.count
            try sampleStore.save(samples)
            samples.removeAll()
            updateBatches()
            note = "Saved \(n) recordings on this Mac."
        } catch { note = "Couldn’t save. Your takes are still here." }
    }

    func deleteSamples() {
        guard !active, mode == .samples else { return }
        samples.removeAll()
        do {
            try sampleStore.erase()
            updateBatches()
            note = "Voice samples deleted."
        } catch { note = "Check the VoiceSamples folder. Some files may remain." }
    }

    private func captureLine(_ desk: Desk) {
        let lines = VoiceSample.lines(name: desk.displayName)
        let index = samples.count
        guard lines.indices.contains(index) else { return }
        let line = lines[index]
        prepareTrial(hold: true)
        engine.recordSample { [weak self] audio, latency in
            guard let self, self.active, self.mode == .samples, self.samples.count == index else { return }
            self.stop()
            self.samples.append(VoiceSample(id: index, prompt: line, audio: audio, readyMS: latency))
            self.note = "Recorded \(index + 1)."
        }
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            self?.failed("Timed out. Hold again when ready.")
        }
    }

    func start(hold: Bool, desk: Desk) {
        guard !active, !unrated, !desk.paused, desk.practice === self,
              hold == (mode == .held || mode == .samples) else { return }
        if mode == .samples { captureLine(desk); return }
        usedBoost = hold && desk.quietSpeech
        usedPack = desk.useVoicePack && SkyDipSpeech.voicePackInstalled
        engine.preferredName = desk.displayName
        engine.vocabulary = desk.vocabulary
        engine.useVoicePack = desk.useVoicePack
        engine.compareHeld = hold && usedPack
        engine.boostQuietSpeech = usedBoost
        prepareTrial(hold: hold)
        engine.start(pushToTalk: hold, locale: desk.useSystemDictation ? .current : Locale(identifier: "en-US"))
        timer = Task { [weak self] in
            for second in 1...3600 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.active else { return }
                if self.mode == .ambient {
                    self.observationSeconds = Int(self.elapsed + (self.armedAt.map { self.now - $0 } ?? 0))
                } else if second >= 45 { break }
            }
            self?.stop()
        }
    }

    func prepareTrial(hold: Bool) {
        clearPending()
        active = true
        held = hold
        note = "Starting microphone…"
    }

    func inputReady(_ isReady: Bool) {
        guard active else { return }
        ready = isReady
        device = MicrophoneRoute.name()
        if mode == .ambient {
            updateDuration()
            armedAt = isReady ? now : nil
        }
        note = isReady ? (mode == .ambient ? "Counting locally" : "Listening") : "Reconnecting microphone…"
    }

    func voiced(_ time: TimeInterval) { if active { lastVoice = time } }
    func meter(_ value: Float) { if active { level = value } }

    func releaseHold() {
        guard held, active, !finishing else { return }
        release = now
        finishing = true
        note = "Finishing…"
        engine.finish()
    }

    func heard(_ text: String, final: Bool) {
        guard active, mode != .samples else { return }
        if mode == .ambient {
            let interrupt = VoiceInterruption.detect(text, final: final)
            if interrupt == .stop || interrupt == .privacy {
                stop()
                note = "Listening stopped."
                return
            }
            guard final else { return }
            let kind = VoiceReadback(text).kind
            switch kind {
            case .command, .dictation, .plan: attempts += 1
            case .protectedAction: attempts += 1; protectedAttempts += 1
            case .reasoning, .answer: interpretations += 1
            default: break
            }
            return
        }
        preview = String(text.prefix(2048))
        guard final else { return }
        ended = now
        outcome = VoiceReadback(text)
        stop()
        unrated = true
        note = "Did SkyDip understand?"
    }

    func empty() {
        guard active, mode != .ambient else { return }
        stop()
        if mode == .samples { note = "Wait for green before speaking."; return }
        unrated = true
        note = "No clear speech. Try holding a little longer."
    }

    func compare(_ choices: SkyDipSpeechChoice) {
        guard active, held, mode == .held else { return }
        ended = now
        stop()
        preview = ""
        pair = choices
        unrated = true
        note = "Which understood you?"
    }

    func vote(apple: Bool, parakeet: Bool) {
        guard let pair, !active, unrated, !apple || !pair.apple.isEmpty,
              !parakeet || pair.parakeet != nil else { return }
        if apple || parakeet {
            outcome = VoiceReadback(apple ? pair.apple : pair.parakeet ?? "")
        }
        record(apple || parakeet ? .right : .wrong, apple: apple, parakeet: parakeet)
    }

    func failed(_ message: String) { stop(); note = message }

    func rate(_ score: Score) {
        guard pair == nil else { return }
        record(outcome == nil ? .missed : score, apple: nil, parakeet: nil)
    }

    private func record(_ score: Score, apple: Bool?, parakeet: Bool?) {
        guard unrated, !active, mode != .ambient else { return }
        func delta(_ start: TimeInterval?) -> Int? {
            guard let start, let ended, ended >= start else { return nil }
            return Int(((ended - start) * 1000).rounded())
        }
        rows.append(Row(mode: mode, correct: score, challenge: challenge, quiet: usedBoost, pack: usedPack,
                        retried: repeatingGoal, apple: apple, parakeet: parakeet, route: outcome?.kind,
                        goal: index % Self.goals.count, releaseToFinalMS: delta(release), voiceEndToFinalMS: delta(lastVoice)))
        index += 1
        repeatingGoal = false
        clearPending()
    }

    func retry() {
        guard unrated, !active, mode != .ambient else { return }
        retries += 1
        repeatingGoal = true
        clearPending()
    }

    func skip() {
        guard !active, !unrated else { return }
        skipped += 1
        repeatingGoal = false
        index += 1
        clearPending()
    }

    private func updateDuration() {
        guard let armedAt else { return }
        elapsed += max(0, now - armedAt)
        self.armedAt = nil
        observationSeconds = Int(elapsed)
    }

    private func clearPending() {
        lastVoice = nil
        ended = nil
        release = nil
        preview = ""
        outcome = nil
        pair = nil
        unrated = false
        note = ""
    }

    func stop() {
        timer?.cancel()
        timer = nil
        updateDuration()
        active = false
        ready = false
        finishing = false
        level = 0
        engine.stop()
        note = ""
    }

    func restart() {
        stop()
        clearPending()
        elapsed = 0
        index = 0
        retries = 0
        skipped = 0
        observationSeconds = 0
        protectedAttempts = 0
        attempts = 0
        interpretations = 0
        repeatingGoal = false
        rows.removeAll()
        samples.removeAll()
    }

    func close() { restart() }

    /// Explicit export only. No audio, text, name, input device or window.
    func saveMetrics() {
        guard !active else { return }
        struct Report: Encodable {
            let version = 2
            let trials: [Row]
            let retries, skipped: Int
            let ambientSeconds, attempted, sensitive, interpretations: Int
        }
        do {
            let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
            let directory = base.appendingPathComponent("SkyDip/Reports", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            let report = Report(trials: rows, retries: retries, skipped: skipped,
                                ambientSeconds: observationSeconds, attempted: attempts,
                                sensitive: protectedAttempts, interpretations: interpretations)
            let url = directory.appendingPathComponent("practice-\(UUID().uuidString).json")
            let data = try JSONEncoder().encode(report)
            guard FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600])
            else { throw SkyDipBlock.invalid }
            note = "Saved counts and timing to SkyDip/Reports."
        } catch { note = "Couldn’t save the local report." }
    }
}

extension Desk {
    func beginPractice() {
        guard practice == nil, !paused, !checkingAccess, review == nil else { return }
        mute()
        stop(Desk.welcome, preserve: true)
        practice = VoicePractice(voice)
        voice.vocabulary = vocabulary
        Task { [weak self] in
            guard let self, self.practice != nil, !self.paused else { return }
            await self.voice.prepare(locale: self.useSystemDictation ? .current : Locale(identifier: "en-US"),
                                     name: self.displayName)
        }
    }

    func endPractice() {
        guard let practice else { return }
        practice.close()
        self.practice = nil
    }
}
