import AVFoundation
import CoreMedia
import Darwin
import Speech

/// Core Audio can choose a larger tap size than requested. With a wireless
/// input the last block may still be in transit when the key goes up.
/// Use the audio clock, not the eventual callback time, as the trim point.
struct SkyDipHoldBoundary {
    let begin: TimeInterval
    var end: TimeInterval?

    func range(frames: Int, ending: TimeInterval) -> Range<Int> {
        guard frames > 0, ending.isFinite, begin.isFinite, begin < ending else { return 0..<0 }
        func index(_ t: TimeInterval) -> Double {
            min(Double(frames), max(0, Double(frames) + (t - ending) * 16_000))
        }
        let first = Int(index(begin).rounded(.up))
        let limit = end.map { $0.isFinite ? Int(index($0).rounded(.down)) : 0 } ?? frames
        return first..<max(first, limit)
    }

    func awaitTail(last: TimeInterval?, quietFrames: Int) -> Bool {
        guard let last, let end, last > begin, last < end, end - last < 0.35 else { return false }
        return quietFrames < 16 * 120
    }
}

/// Adapted from MiniSkydive-Pro's microphone stall monitor. Callback
/// delivery, including real silence, indicates a healthy audio route.
struct SkyDipAudioHealth {
    private var last: TimeInterval?
    private var changes = [TimeInterval]()
    mutating func started(at time: TimeInterval) { last = time }
    mutating func received(at time: TimeInterval) { last = time }
    func stalled(at time: TimeInterval) -> Bool { last.map { time - $0 > 3.5 } ?? false }
    mutating func nextDelay(at time: TimeInterval) -> TimeInterval? {
        changes.removeAll { time - $0 > 20 }
        guard changes.count < 3 else { return nil }
        changes.append(time)
        return [0.25, 0.50, 1.0][changes.count - 1]
    }
}

public enum SkyDipSecondPass: String, Sendable, Codable {
    case parakeet = "Parakeet"
    case qwen = "Qwen"
}

/// Both transcripts of a single held utterance. A missing second opinion is
/// never agreement. In particular, do not normalize a payload, number or URL.
public struct SkyDipSpeechChoice: Sendable, Identifiable {
    public let id = UUID()
    public let apple: String
    public let engine: SkyDipSecondPass
    public let second: String?
    package private(set) var navigationWinner: String?

    // A clipped final consonant can leave TWO valid commands. The third
    // reading can only support an existing choice with the same direction.
    // It cannot supply a command, target, number or text of its own.
    private static func navigation(_ raw: String) -> (direction: String, noun: String)? {
        let line = SkyDipIntent.canonical(raw).lowercased()
        guard line.count <= 64, line.allSatisfy({ $0.isLetter || $0 == " " }) else { return nil }
        let words = line.split(separator: " ")
        guard let noun = words.last, let direction = words.dropLast().last,
              direction == "next" || direction == "previous",
              ["", "go to", "go to the", "switch to", "switch to the"].contains(words.dropLast(2).joined(separator: " "))
        else { return nil }
        switch (noun, SkyDipCommand.parse(line)) {
        case ("tab", .nextTab), ("tab", .previousTab), ("app", .windows(.otherApp)),
             ("window", .windows(.recent)): return (String(direction), String(noun))
        default: return nil
        }
    }
    package var needsNavigationVote: Bool {
        guard engine == .qwen, let second, let a = Self.navigation(apple), let b = Self.navigation(second)
        else { return false }
        return a.direction == b.direction && a.noun != b.noun
    }
    package func voting(_ reading: String?) -> Self {
        guard needsNavigationVote, let second, let reading, let vote = Self.navigation(reading),
              let a = Self.navigation(apple), let b = Self.navigation(second),
              vote.direction == a.direction else { return self }
        var result = self
        if vote.noun == a.noun { result.navigationWinner = apple }
        if vote.noun == b.noun { result.navigationWinner = second }
        return result
    }
    public var parakeet: String? { engine == .parakeet ? second : nil }
    public init(apple: String, parakeet: String?) {
        self.init(apple: apple, second: parakeet, engine: .parakeet)
    }
    public init(apple: String, second: String?, engine: SkyDipSecondPass) {
        self.engine = engine
        self.apple = apple.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = second?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.second = trimmed?.isEmpty == false ? trimmed : nil
    }
    public var agree: Bool {
        guard let second, !apple.isEmpty else { return false }
        if apple == second { return true }
        func normal(_ s: String) -> String {
            String(s.lowercased().dropLast(s.last == "." ? 1 : 0))
        }
        // Only a narrow set of model-free, payload-free instructions can
        // agree by effect. Require both unedited phrases to resolve, without
        // correction, chaining, quotes or missing digits.
        guard let first = SkyDipCommand.parse(apple), first == SkyDipCommand.parse(second) else { return false }
        if normal(apple) != normal(second) {
            for value in [normal(apple), normal(second)] {
                guard value.count <= 72, value.allSatisfy({ $0.isLetter || $0 == " " }),
                      Set(value.split(separator: " ")).isDisjoint(with: ["actually", "instead", "and",
                          "then", "no", "not", "unless", "except", "or", "never", "if", "wait"]) else { return false }
            }
            switch first {
            case .nextTab, .previousTab, .openApp: return true
            default: return false
            }
        }
        switch first {
        case .nextTab, .previousTab, .newTab, .scroll, .openApp, .windows,
             .stop, .pause, .clearMarks, .browserBack, .browserForward: return true
        default: return false
        }
    }
}

/// On-device dictation. The native command grammar is English. Partial text is for display only.
/// Continuous listening rearms after each utterance. Release PTT with finish()
/// and use stop() for Escape, including while the decoder is finalizing.
@MainActor
public final class SkyDipSpeech {
    public var onText: ((String, Bool) -> Void)?
    public var onActivity: (() -> Void)?
    /// Midpoint of the final referent word on the same uptime clock as AX samples.
    public var onReference: ((TimeInterval) -> Void)?
    private var streamOrigin: TimeInterval = 0
    /// Release listening UI and transient observations even if there is no command.
    public var onEmptyUtterance: (() -> Void)?
    public var onError: ((String) -> Void)?
    public var onLevel: ((Float) -> Void)?
    /// Recording is ready only after the first converted microphone block,
    /// including after an input route change.
    public var onInputReady: ((Bool) -> Void)?

    typealias Report = @MainActor (SkyDipSpeechEvent) -> Void
    typealias Factory = @MainActor (@escaping Report) -> SkyDipRecognition

    // All endpoint decisions use the converted sample clock, independent of
    // microphone rate, tap size and the speed of callbacks on the main actor.
    private static let preRollLength = 320 * 16
    private static let shortPause = 160 * 16
    private static let longPause = 450 * 16
    private var endpoint = SkyDipSpeech.longPause
    private var locale = Locale(identifier: "en-US")
    public var preferredName = ""
    package var microphoneUID = ""
    public var vocabulary = ""
    public var useVoicePack = true
    package var useQuietPack = true
    private var memoryWatch: DispatchSourceMemoryPressure?
    private var memoryConstrained = false
    private var checkEngine: SkyDipSecondPass = .parakeet
    /// Normal continuous listening always uses the original thresholds.
    /// With continuous whisper, gain is applied only AFTER voice detection.
    public var boostQuietSpeech = false
    public var compareHeld = false
    package var compareContinuous = false
    public var onComparison: ((SkyDipSpeechChoice) -> Void)?
    private var continuousCheck: Bool { !pushToTalk && compareContinuous && checkEngine == .qwen }
    private var comparing: Bool { (pushToTalk ? compareHeld : continuousCheck) && onComparison != nil }
    private var softInput = SkyDipSoftInput()
    public var onVoicedSample: ((TimeInterval) -> Void)?
    public static var voicePackInstalled: Bool {
        SkyDipVoicePack(root: SkyDipVoicePack.root, script: SkyDipVoicePack.bundled) != nil
    }
    package static var quietPackInstalled: Bool { SkyDipVoicePack.validQuietPack(at: SkyDipVoicePack.quietRoot) }
    var checker: SkyDipVoiceChecking?
    var navigationChecker: SkyDipVoiceChecking?
    private var voting = false
    private var captured = Data()
    private var tooLong = false
    private var checkID: UInt64 = 0
    private var attempted = false
    private var pending = false
    private var alternate: String?
    private var waitingForCheck: String?
    private var checkDeadline: Task<Void, Never>?

    public func unloadVoicePack() {
        navigationChecker?.retire(immediate: true)
        navigationChecker = nil
        checker?.retire(immediate: true)
        checker = nil
    }

    /// Ordinary holds and hands-free commands never initialize the large decoder.
    func canUseQuietPack(hold: Bool, locale: Locale) -> Bool {
        (hold ? compareHeld : compareContinuous) && onComparison != nil && useQuietPack && !memoryConstrained &&
            locale.language.languageCode?.identifier == "en"
    }

    static func desktopTerms(name: String, vocabulary: String) -> String {
        let candidate = name.prefix(60).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        let words = spelling(candidate) ? candidate : ""
        var result = (words.isEmpty ? "" : words + ", ") +
            "Mac, Safari, Chrome, Finder, Notes, Calendar, Mail, Photos, Messages, Zoom, " +
            "Maps, Music, Preview, Pages, TextEdit, Slack, Settings, SkyDip, Dock, " +
            "menu, window, profile, tab, link, sidebar, toolbar, folder, shortcut, screen"
        let fixed = hints(name: "").count
        for term in hints(name: "", vocabulary: vocabulary).dropFirst(fixed) {
            if result.utf8.count + term.utf8.count + 3 > 1024 { break }
            result += ", " + term
        }
        return result + "."
    }

    private func chooseVerifier(hold: Bool, locale: Locale) {
        if (hold ? compareHeld : compareContinuous) && useQuietPack {
            // The initial warning may predate our dispatch source. Sample
            // once per session so a loaded Mac need not page in another model.
            watchMemory()
            var pressure: Int32 = 0
            var size = MemoryLayout<Int32>.size
            if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &size, nil, 0) == 0 {
                memoryConstrained = pressure > 1
            }
        }
        if canUseQuietPack(hold: hold, locale: locale) {
            let terms = Self.desktopTerms(name: preferredName, vocabulary: vocabulary)
            if let pack = checker as? SkyDipVoicePack, pack.engine == .qwen, pack.vocabulary == terms { return }
            if let pack = SkyDipVoicePack(quiet: SkyDipVoicePack.quietRoot, vocabulary: terms) {
                unloadVoicePack()
                checker = pack
                watchMemory()
                return
            }
        }
        if let pack = checker as? SkyDipVoicePack, pack.engine == .qwen { unloadVoicePack() }
        if useVoicePack && locale.language.languageCode?.identifier == "en" {
            if checker == nil { checker = SkyDipVoicePack(root: SkyDipVoicePack.root, script: SkyDipVoicePack.bundled) }
        } else { unloadVoicePack() }
    }

    /// Start model preparation on a deliberate switch to Whisper. No device
    /// is opened. Retire even if the user never presses the shortcut.
    package func prepareWhisper(locale: Locale) {
        guard inputTask == nil, capture == nil, !pushToTalk, !finalizing,
              canUseQuietPack(hold: true, locale: locale) else { return }
        chooseVerifier(hold: true, locale: locale)
        guard let pack = checker as? SkyDipVoicePack, pack.engine == .qwen else { return }
        pack.warm()
        pack.retire(immediate: false)
    }

    private func watchMemory() {
        guard memoryWatch == nil else { return }
        let watch = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        watch.setEventHandler { [weak self] in
            guard let self, let event = self.memoryWatch?.data else { return }
            self.handlePressure(event)
        }
        memoryWatch = watch
        watch.resume()
    }

    func handlePressure(_ event: DispatchSource.MemoryPressureEvent) {
        memoryConstrained = !event.isDisjoint(with: [.warning, .critical])
        guard memoryConstrained else { return }
        // Avoid cutting a command off on a transient warning. A critical
        // event always discards the extra worker, leaving a visible review.
        if inputTask == nil || !pushToTalk || event.contains(.critical) { unloadVoicePack() }
    }

    private static func wordsToVerify(_ text: String) -> [String] {
        guard text.utf8.count <= 1024, !text.contains(where: { "\"“”‘’';\n".contains($0) }),
              !SkyDipIntent.canonical(text).contains("?") else { return [] }
        return text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func ambiguous(_ text: String) -> Bool {
        let words = wordsToVerify(text)
        guard words.count >= 2, let last = words.last else { return false }
        if words.starts(with: ["tied", "the"]) || words.starts(with: ["tight", "the"]) { return true }
        if words.starts(with: ["type", "the", "woods"]) || words.starts(with: ["type", "the", "wood"]) { return true }
        return ["next", "previous", "new"].contains(words[words.count - 2])
            && ["time", "tap", "tag", "chat", "tad", "cab", "pad", "top"].contains(last)
    }

    /// Offer a repair for an uncertain navigation transcript. The caller
    /// must wait for an explicit user gesture and must not route this to AI.
    public static func suggestedTab(for text: String) -> String? {
        guard ambiguous(text) else { return nil }
        let stem = wordsToVerify(text).dropLast().joined(separator: " ")
        let proposal = SkyDipIntent.canonical(stem + " tab")
        switch SkyDipCommand.parse(proposal) {
        case .nextTab: return "Next tab"
        case .previousTab: return "Previous tab"
        case .newTab: return "New tab"
        default: return nil
        }
    }

    /// Two independent recognizers must agree on the request except for the
    /// ambiguous sound. Never add a click, close, launch or free-form task.
    static func verified(_ primary: String, by other: String?) -> String {
        guard let other, ambiguous(primary) else { return primary }
        let first = wordsToVerify(primary)
        let second = wordsToVerify(other)
        guard first.count == second.count else { return primary }
        switch SkyDipCommand.parse(SkyDipIntent.canonical(other)) {
        case .nextTab, .previousTab, .newTab:
            if first.dropLast() == second.dropLast(), second.last == "tab" { return other }
        case .draft:
            if first.count > 3, ["tied", "tight", "type"].contains(first[0]), second[0] == "type",
               first[1] == "the", second[1] == "the",
               ["word", "words", "wood", "woods"].contains(first[2]), ["word", "words"].contains(second[2]),
               first.dropFirst(3) == second.dropFirst(3) {
                // Only the prefix was in doubt. Retain spelling, case and
                // punctuation from the primary dictation after that prefix.
                let parts = primary.split(maxSplits: 3, whereSeparator: \.isWhitespace)
                guard parts.count == 4, parts[2].lowercased() == first[2] else { return primary }
                return "Type the \(second[2]) " + parts[3]
            }
        default: break
        }
        return primary
    }

    private static func spelling(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = SkyDipImpact.normalized(text)
        return !normalized.isEmpty && SkyDipInput.safeLabel(text) &&
            !SkyDipIntent.startsAction(normalized) && SkyDipCommand.parse(text) == nil
    }

    static func hints(name: String, vocabulary: String = "") -> [String] {
        let owner = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var terms = ["Chrome", "Google Chrome", "Safari", "next tab", "previous tab",
                     "switch to the next tab", "switch tabs", "new tab", "close tab",
                     "open Chrome", "close Chrome", "profile", "SkyDip", "TextEdit", "Finder"]
        if owner.count <= 80, spelling(owner) { terms.insert(owner, at: 0) }
        var seen = Set(terms.map { $0.lowercased() })
        for part in vocabulary.prefix(2048).split(whereSeparator: { $0 == "," || $0.isNewline }) {
            let word = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty, word.count <= 48, word.split(separator: " ").count <= 5,
                  word.contains(where: \.isLetter),
                  word.allSatisfy({ $0.isLetter || $0.isNumber || " +#’'&.-".contains($0) }),
                  spelling(word),
                  seen.insert(word.lowercased()).inserted else { continue }
            terms.append(word)
            if terms.count == 64 { break }
        }
        return terms
    }

    /// Only resolve a very close navigation hypothesis if the recognizer
    /// independently offered the complete tab command. Never synthesize an
    /// application, close, edit or click from a lower-ranked transcript.
    static func preferred(_ primary: String, alternatives: [String]) -> String {
        func words(_ text: String) -> [String] {
            text.lowercased().split { !$0.isLetter }.map(String.init)
        }
        guard !primary.contains("?"), alternatives.count > 1 else { return primary }
        let first = words(primary)
        guard first.count >= 2, let last = first.last,
              ["time", "chat", "tap", "tag", "tad", "pad", "top", "cab"].contains(last),
              ["next", "previous"].contains(first[first.count - 2]) else { return primary }
        for candidate in alternatives.dropFirst().prefix(5) {
            let guess = words(candidate)
            guard first.dropLast() == guess.dropLast(), guess.last == "tab" else { continue }
            switch SkyDipCommand.parse(SkyDipIntent.canonical(candidate)) {
            case .nextTab, .previousTab: return candidate
            default: break
            }
        }
        return primary
    }

    private var capture: SkyDipMicrophone?
    private var boundary: SkyDipHoldBoundary?
    private var lastBlockEnd: TimeInterval?
    private var tailTimer: Task<Void, Never>?
    private var health = SkyDipAudioHealth()
    private var monitor: Task<Void, Never>?
    private var inputTask: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var factory: Factory?
    private var prepared: (locale: String, name: String, words: String, make: Factory, time: TimeInterval)?
    private var recognition: SkyDipRecognition?
    private var generation: UInt64 = 0
    private var utterance: UInt64 = 0
    private var pushToTalk = false
    private var releasing = false
    private var finalizing = false
    private var checkedPause = false
    private var preview = ""
    private var gate = SkyDipSpeechGate()
    private var preRoll: [AVAudioPCMBuffer] = []
    private var preRollFrames = 0
    private var meterFrames = 0

    public init() {}

    deinit {
        memoryWatch?.cancel()
        tailTimer?.cancel()
        checkDeadline?.cancel()
        monitor?.cancel()
        inputTask?.cancel()
        deadline?.cancel()
        capture?.close()
        if let recognition { Task { @MainActor in recognition.cancel() } }
    }

    /// Resolve installed assets ahead of the first request without opening
    /// an audio device, downloading an asset or requesting permission.
    public func prepare(locale: Locale, name: String) async {
        let token = generation
        let words = vocabulary
        guard inputTask == nil, let make = await Self.installedAnalyzer(locale: locale, name: name, vocabulary: words),
              !Task.isCancelled, generation == token, inputTask == nil else { return }
        prepared = (locale.identifier, name, words, make, ProcessInfo.processInfo.systemUptime)
    }

    public func start(pushToTalk: Bool) {
        start(pushToTalk: pushToTalk, locale: Locale(identifier: "en-US"))
    }

    public func start(pushToTalk: Bool, locale: Locale) {
        stop()
        if pushToTalk { boundary = .init(begin: ProcessInfo.processInfo.systemUptime) }
        health = SkyDipAudioHealth()
        self.locale = locale
        self.pushToTalk = pushToTalk
        chooseVerifier(hold: pushToTalk, locale: locale)
        checkEngine = (checker as? SkyDipVoicePack)?.engine ?? .parakeet
        openMicrophone(afterRouteChange: false)
    }

    public func finish() {
        guard pushToTalk, !releasing else { return }
        releasing = true
        if let capture {
            boundary?.end = ProcessInfo.processInfo.systemUptime
            if boundary?.awaitTail(last: lastBlockEnd, quietFrames: gate.quietFrames) == true {
                // Do not wait on a quiet tail. Never submit a sample after
                // release, even if the final tap arrived late.
                let token = generation
                tailTimer = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(125)) } catch { return }
                    guard let self, self.generation == token, self.releasing else { return }
                    self.capture?.close()
                }
            } else { capture.close() }
        } else {
            endPushToTalk()
        }
    }

    private func admitted(_ block: SkyDipMicrophone.Block) -> TimeInterval? {
        guard let boundary else { return block.end }
        let delivered = block.end
        lastBlockEnd = delivered
        if let end = boundary.end, delivered >= end {
            tailTimer?.cancel()
            capture?.close()
        }
        let blockFrames = Int(block.audio.frameLength)
        let range = boundary.range(frames: blockFrames, ending: delivered)
        guard !range.isEmpty, let pcm = block.audio.int16ChannelData?[0] else { return nil }
        if range.lowerBound > 0 {
            memmove(pcm, pcm.advanced(by: range.lowerBound), range.count * MemoryLayout<Int16>.size)
        }
        block.audio.frameLength = AVAudioFrameCount(range.count)
        return delivered - Double(blockFrames - range.upperBound) / 16_000
    }

    /// Explicit sample collection has no decoder or command callbacks. Start
    /// from a local press only. Escape, device switches and timeouts discard.
    public func recordSample(_ receive: @escaping @MainActor (Data, Int) -> Void) {
        stop()
        pushToTalk = true
        let token = generation
        let started = ProcessInfo.processInfo.systemUptime
        boundary = .init(begin: started)
        onInputReady?(false)
        inputTask = Task { [weak self] in
            do {
                try await Self.authorizeMicrophone()
                guard self?.generation == token, !Task.isCancelled else { return }
                let mic = try SkyDipMicrophone(uid: self?.microphoneUID ?? "")
                self?.capture = mic
                var audio = Data()
                var latency: Int?
                var peak = 0
                for try await block in mic.buffers {
                    guard self?.generation == token, !Task.isCancelled else { return }
                    guard self?.admitted(block) != nil else { continue }
                    let audioBuffer = block.audio
                    guard let pcm = audioBuffer.int16ChannelData?[0] else { continue }
                    let count = Int(audioBuffer.frameLength)
                    guard audio.count + count * 2 <= SkyDipVoicePack.maxBytes else {
                        throw SpeechFailure("Try a shorter sample. Keep it under eight seconds.")
                    }
                    if latency == nil {
                        latency = Int(max(0, (ProcessInfo.processInfo.systemUptime - started) * 1000))
                        self?.onInputReady?(true)
                    }
                    audio.append(UnsafeRawPointer(pcm).assumingMemoryBound(to: UInt8.self), count: count * 2)
                    var level = 0
                    for i in 0..<count { level = max(level, abs(Int(pcm[i]))) }
                    peak = max(peak, level)
                    self?.onLevel?(min(1, Float(level) / 2200))
                }
                guard let self, self.generation == token, !Task.isCancelled else { return }
                guard self.releasing else { throw SpeechFailure("Input changed. Record this line again.") }
                guard let latency, audio.count >= 8_000, peak > 24 else {
                    throw SpeechFailure("No clear sample. Speak after the green light.")
                }
                self.stop()
                receive(audio, latency)
            } catch {
                if self?.generation == token { self?.fail((error as? SpeechFailure)?.localizedDescription ?? "Check the mic and try again.") }
            }
        }
    }

    public func stop() {
        generation &+= 1
        tailTimer?.cancel()
        tailTimer = nil
        boundary = nil
        lastBlockEnd = nil
        if memoryConstrained { unloadVoicePack() }
        else {
            checker?.retire(immediate: false)
            navigationChecker?.retire(immediate: false)
        }
        monitor?.cancel()
        monitor = nil
        inputTask?.cancel()
        inputTask = nil
        capture?.close()
        capture = nil
        factory = nil
        pushToTalk = false
        releasing = false
        resetUtterance()
        gate = SkyDipSpeechGate()
        softInput = SkyDipSoftInput()
        preRoll.removeAll()
        preRollFrames = 0
        meterFrames = 0
    }

    private func openMicrophone(afterRouteChange: Bool) {
        let token = generation
        let requested = locale
        let owner = preferredName
        let words = vocabulary
        onInputReady?(false)
        inputTask = Task { [weak self] in
            do {
                if afterRouteChange {
                    guard let delay = self?.health.nextDelay(at: ProcessInfo.processInfo.systemUptime) else {
                        throw SpeechFailure("The microphone keeps disconnecting. Check Sound input and try again.")
                    }
                    try await Task.sleep(for: .seconds(delay))
                }
                try Task.checkCancellation()
                try await Self.authorizeMicrophone()
                try Task.checkCancellation()
                self?.checker?.warm()
                // Buffer the start of this user-initiated hold while checking
                // installed speech assets. Do not leave a microphone running
                // while a separate speech-authorization alert is on screen.
                let earlyMic: SkyDipMicrophone?
                if self?.pushToTalk == true && SFSpeechRecognizer.authorizationStatus() == .authorized {
                    earlyMic = try SkyDipMicrophone(uid: self?.microphoneUID ?? "")
                    self?.capture = earlyMic
                } else { earlyMic = nil }
                let make: Factory
                if let cached = self?.prepared, cached.locale == requested.identifier, cached.name == owner, cached.words == words,
                   ProcessInfo.processInfo.systemUptime - cached.time < 600 {
                    make = cached.make
                } else if let installed = await Self.installedAnalyzer(locale: requested, name: owner, vocabulary: words) {
                    guard self?.generation == token else { return }
                    self?.prepared = (requested.identifier, owner, words, installed, ProcessInfo.processInfo.systemUptime)
                    make = installed
                } else {
                    try Task.checkCancellation()
                    make = try await Self.localFallback(locale: requested, name: owner, vocabulary: words)
                }
                guard self?.generation == token else { return }
                let mic = try earlyMic ?? SkyDipMicrophone(uid: self?.microphoneUID ?? "")
                self?.factory = make
                self?.capture = mic
                self?.health.started(at: ProcessInfo.processInfo.systemUptime)
                self?.monitor = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                        guard let self, self.generation == token, !self.releasing else { return }
                        if self.health.stalled(at: ProcessInfo.processInfo.systemUptime) {
                            self.capture?.close()
                            return
                        }
                    }
                }
                var ready = false
                for try await buffer in mic.buffers {
                    guard let self, self.generation == token else { return }
                    guard let end = self.admitted(buffer) else { continue }
                    if !ready {
                        ready = true
                        self.onInputReady?(true)
                        guard self.generation == token else { return }
                    }
                    self.health.received(at: ProcessInfo.processInfo.systemUptime)
                    self.consume(buffer.audio, blockEnd: end)
                }
                guard let self, self.generation == token else { return }
                self.capture = nil
                if self.releasing {
                    self.endPushToTalk()
                } else {
                    // A new input device requires a fresh format, converter and clock.
                    if self.recognition != nil { self.onEmptyUtterance?() }
                    guard self.generation == token else { return }
                    let held = self.pushToTalk
                    self.stop()
                    self.pushToTalk = held
                    if held { self.boundary = .init(begin: ProcessInfo.processInfo.systemUptime) }
                    self.openMicrophone(afterRouteChange: true)
                }
            } catch {
                guard self?.generation == token else { return }
                self?.fail(error.localizedDescription)
            }
        }
    }

    private func endPushToTalk() {
        guard let recognition else {
            stop()
            onEmptyUtterance?()
            return
        }
        // A release next to the last consonant can truncate Dictation's
        // word boundary. Supply the missing silence in one decoder block.
        // The mic is already closed. Never pad the recording or its clock.
        let missing = Self.shortPause - gate.quietFrames
        if missing > 0, let zeros = AVAudioPCMBuffer(pcmFormat: SkyDipSpeechConverter.format,
                                                  frameCapacity: AVAudioFrameCount(missing)) {
            zeros.frameLength = zeros.frameCapacity
            zeros.int16ChannelData?[0].update(repeating: 0, count: missing)
            guard recognition.append(zeros) else { return fail("Speech input fell behind. Please try again.") }
        }
        finalize()
    }

    private func resetUtterance(keepHeldAudio: Bool = false) {
        utterance &+= 1
        discardCheck()
        if !keepHeldAudio {
            captured = Data()
            tooLong = false
        }
        deadline?.cancel()
        deadline = nil
        recognition?.cancel()
        recognition = nil
        finalizing = false
        checkedPause = false
        endpoint = Self.longPause
        preview = ""
    }

    private func fail(_ message: String) {
        stop()
        onError?(message)
    }

    // File replay and tests inject the decoder here, bypassing all device access.
    func beginReplay(pushToTalk: Bool, engine: SkyDipSecondPass? = nil, factory: @escaping Factory) {
        stop()
        checkEngine = engine ?? (checker as? SkyDipVoicePack)?.engine ?? .parakeet
        checker?.warm()
        self.pushToTalk = pushToTalk
        self.factory = factory
    }

    private func collect(_ audio: AVAudioPCMBuffer) {
        guard checker != nil, !tooLong, let samples = audio.int16ChannelData?[0] else { return }
        let n = Int(audio.frameLength) * 2
        guard captured.count + n <= SkyDipVoicePack.maxBytes else {
            captured = Data()
            tooLong = true
            discardCheck()
            return
        }
        captured.append(UnsafeRawPointer(samples).assumingMemoryBound(to: UInt8.self), count: n)
    }

    private func discardCheck() {
        checkID &+= 1
        voting = false
        attempted = false
        pending = false
        alternate = nil
        waitingForCheck = nil
        checkDeadline?.cancel()
        checkDeadline = nil
    }

    private func checkSpeech(force: Bool = false) {
        guard let checker, !attempted, !captured.isEmpty,
              force || preview.isEmpty || Self.ambiguous(preview) ||
              (endpoint == Self.longPause && preview.count <= 80 && Self.needsCheckpoint(preview)) else { return }
        let id = checkID
        attempted = true
        pending = true
        if !checker.decode(captured, reply: { [weak self] text in
            guard let self, self.checkID == id, self.pending else { return }
            self.pending = false
            self.alternate = text
            if let final = self.waitingForCheck { self.commit(final); return }
            self.shortenConfirmedNavigation()
        }) {
            pending = false
            attempted = false
        }
    }

    private func shortenConfirmedNavigation() {
        guard !pushToTalk, !finalizing, let alternate,
              preview.isEmpty || Self.verified(preview, by: alternate) != preview else { return }
        switch SkyDipCommand.parse(SkyDipIntent.canonical(alternate)) {
        case .nextTab, .previousTab, .newTab:
            endpoint = min(endpoint, 240 * 16)
            if gate.quietFrames >= endpoint { finalize() }
        case .openApp:
            endpoint = min(endpoint, 320 * 16)
            if gate.quietFrames >= endpoint { finalize() }
        default: break
        }
    }

    /// The tap and file replay both supply owned, 16 kHz mono Int16 blocks.
    func consume(_ buffer: AVAudioPCMBuffer, blockEnd: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let factory, let samples = buffer.int16ChannelData?[0] else { return }
        let session = generation
        let count = Int(buffer.frameLength)
        // Keep the verifier independent of Apple's energy gate and gain
        // envelope. The first whispered consonant can precede that gate.
        // Only explicit paired holds retain this bounded, unmodified PCM.
        if comparing && pushToTalk { collect(buffer) }
        if boostQuietSpeech && pushToTalk { softInput.process(samples, count: count) }
        let wasActive = gate.active
        let previousQuiet = gate.quietFrames
        let level = gate.measure(samples, count: count, quiet: continuousCheck && checker != nil)
        if gate.active, gate.quietFrames < count {
            onVoicedSample?(blockEnd - Double(gate.quietFrames) / 16_000)
        }
        meterFrames += count
        if meterFrames >= 640 {
            meterFrames = 0
            onLevel?(level)
            guard session == generation else { return }
        }

        if !wasActive {
            preRoll.append(buffer)
            preRollFrames += count
            while preRollFrames - Int(preRoll[0].frameLength) >= Self.preRollLength {
                preRollFrames -= Int(preRoll.removeFirst().frameLength)
            }
            guard gate.active else { return }
            // A barge-in invalidates a previous, still pending command.
            resetUtterance(keepHeldAudio: comparing && pushToTalk)
            if continuousCheck { softInput = SkyDipSoftInput() }
            let id = utterance
            streamOrigin = blockEnd - Double(preRollFrames) / 16_000
            onActivity?()
            guard session == generation, id == utterance else { return }
            let decoder = factory { [weak self] event in
                guard let self, self.utterance == id else { return }
                self.receive(event)
            }
            recognition = decoder
            for block in preRoll {
                prepareDecodedBlock(block)
                guard decoder.append(block) else { return fail("Speech input fell behind. Please try again.") }
            }
            preRoll.removeAll(keepingCapacity: true)
            preRollFrames = 0
        } else {
            if attempted && gate.quietFrames < previousQuiet + count {
                discardCheck()
                if !pushToTalk { endpoint = Self.pauseFrames(for: preview) }
            }
            prepareDecodedBlock(buffer)
            guard recognition?.append(buffer) == true else { return fail("Speech input fell behind. Please try again.") }
        }

        if checker != nil, !finalizing, (!comparing || continuousCheck), gate.quietFrames >= 130 * 16 {
            checkSpeech(force: continuousCheck)
        }
        guard !pushToTalk, gate.quietFrames >= Self.shortPause else {
            checkedPause = false
            return
        }
        if gate.quietFrames >= endpoint {
            finalize()
        } else if !checkedPause {
            checkedPause = true
            // A short utterance can end before the first progressive result.
            // Ask for that range now, keeping the stream open for corrections.
            if Self.needsCheckpoint(preview) { recognition?.checkpoint() }
        }
    }

    private func prepareDecodedBlock(_ buffer: AVAudioPCMBuffer) {
        if !comparing || !pushToTalk { collect(buffer) }
        if continuousCheck, boostQuietSpeech, let samples = buffer.int16ChannelData?[0] {
            softInput.process(samples, count: Int(buffer.frameLength))
        }
    }

    private static func needsCheckpoint(_ text: String) -> Bool {
        let first = text.lowercased().split { !$0.isLetter }.first
        guard let first else { return true }
        return ["next", "previous", "switch", "scroll", "stop", "cancel", "pause", "new", "open", "close", "launch"].contains(first)
    }

    // Decide once per revised partial. Cut the tail on clearly punctuated
    // questions, leaving the correction window intact for open-ended actions.
    static func pauseFrames(for text: String) -> Int {
        switch SkyDipCommand.parse(SkyDipIntent.canonical(text)) {
        case .nextTab, .previousTab, .newTab, .stop, .pause, .clearMarks: return shortPause
        case .selectTab: return 240 * 16
        case .openApp, .windows, .browserBack, .browserForward: return 320 * 16
        case .closeWindow, .closeTab: return 340 * 16
        case .scroll(let count) where abs(count) > 1: return shortPause
        case nil where text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?"):
            let words = text.lowercased().split(whereSeparator: { !$0.isLetter })
            if words.count >= 3, let first = words.first,
               ["what", "why", "when", "where", "who", "how"].contains(first),
               !words.contains("actually") { return 320 * 16 }
        default: break
        }
        return longPause
    }

    private func finalize() {
        guard !finalizing, let recognition else { return }
        finalizing = true
        checkSpeech(force: comparing)
        gate.resetSpeech()
        let id = utterance
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, self?.utterance == id else { return }
            if self?.comparing == true, let final = self?.waitingForCheck {
                self?.commit(final)
            } else {
                self?.fail("On-device speech recognition timed out. Please try again.")
            }
        }
        recognition.finish()
    }

    static func checkWait(engine: SkyDipSecondPass, comparing: Bool, warm: Bool) -> Int {
        guard comparing else { return 125 }
        guard engine == .qwen else { return 950 }
        return warm ? 2200 : 3500
    }

    private func receive(_ event: SkyDipSpeechEvent) {
        switch event {
        case .reference(let seconds):
            let time = streamOrigin + seconds
            if seconds.isFinite, seconds >= 0, time <= ProcessInfo.processInfo.systemUptime + 0.04 {
                onReference?(time)
            }
        case .partial(let text):
            guard text != preview else { return }
            preview = text
            if !pushToTalk {
                endpoint = Self.pauseFrames(for: text)
                shortenConfirmedNavigation()
                if gate.quietFrames >= endpoint { finalize() }
            }
            onText?(text, false)
        case .finished(let text):
            // A recognizer that ended before our endpoint may have missed a correction.
            guard finalizing else { return fail("Speech recognition ended early. Please repeat the command.") }
            let final = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard waitingForCheck == nil else { return }
            if checker != nil, comparing || Self.ambiguous(final) {
                checkSpeech(force: true)
                if pending {
                    waitingForCheck = final
                    let id = checkID
                    let limit = Self.checkWait(engine: checkEngine, comparing: comparing,
                                               warm: (checker as? SkyDipVoicePack)?.hasDecoded == true)
                    checkDeadline = Task { [weak self] in
                        do { try await Task.sleep(for: .milliseconds(limit)) } catch { return }
                        guard let self, self.checkID == id else { return }
                        self.commit(final)
                    }
                    return
                }
            }
            commit(final)
        case .failed(let message):
            fail(message)
        }
    }

    private func deliver(_ choices: SkyDipSpeechChoice) {
        let callback = onComparison
        if pushToTalk { stop() }
        else {
            resetUtterance()
            navigationChecker?.retire(immediate: false)
            // Long silences should cost as little as a muted session.
            checker?.retire(immediate: false)
        }
        if choices.apple.isEmpty && choices.second == nil { onEmptyUtterance?() }
        else { callback?(choices) }
    }

    /// The installed lightweight checker breaks a reversible navigation
    /// tie only. It is cold until a conflict, never records more audio,
    /// and cannot hold up an unrelated command or a stop.
    private func decideNavigation(_ choices: SkyDipSpeechChoice) -> Bool {
        guard useVoicePack, !memoryConstrained, !captured.isEmpty,
              captured.count <= 4 * 32_000, choices.needsNavigationVote else { return false }
        if navigationChecker == nil {
            navigationChecker = SkyDipVoicePack(root: SkyDipVoicePack.root, script: SkyDipVoicePack.bundled)
        }
        guard let voter = navigationChecker else { return false }
        let id = checkID
        voting = true
        pending = false
        guard voter.decode(captured, reply: { [weak self] text in
            guard let self, self.checkID == id, self.voting else { return }
            self.deliver(choices.voting(text))
        }) else { voting = false; return false }
        guard checkID == id else { return true }
        checkDeadline?.cancel()
        deadline?.cancel()
        checkDeadline = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            guard let self, self.checkID == id, self.voting else { return }
            self.deliver(choices)
        }
        return true
    }

    private func commit(_ primary: String) {
        guard !voting else { return }
        if comparing {
            let choices = SkyDipSpeechChoice(apple: primary, second: alternate, engine: checkEngine)
            if !decideNavigation(choices) { deliver(choices) }
            return
        }
        let final = Self.verified(primary, by: alternate)
        let clearPreview = !preview.isEmpty
        if pushToTalk { stop() }
        else { resetUtterance() }
        if !final.isEmpty {
            onText?(final, true)
        } else {
            let token = generation
            if clearPreview { onText?("", false) }
            if generation == token { onEmptyUtterance?() }
        }
    }

    private static func authorizeMicrophone() async throws {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            try requireUsageDescription("NSMicrophoneUsageDescription")
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw SpeechFailure("Allow microphone access in System Settings → Privacy & Security → Microphone.")
        }
    }

    private static func requireUsageDescription(_ key: String) throws {
        guard let text = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SpeechFailure("This app needs \(key) in Info.plist to request permission.")
        }
    }

    public static func engineName(locale: Locale) async -> String {
        if await installedAnalyzer(locale: locale, dictation: true) != nil { return "Apple Dictation" }
        if await installedAnalyzer(locale: locale, dictation: false) != nil { return "Apple Speech" }
        return "System recognizer"
    }

    static func installedAnalyzer(locale: Locale = Locale(identifier: "en-US"), name: String = "",
                                  vocabulary: String = "", dictation: Bool? = nil, shortForm: Bool = false) async -> Factory? {
        // FoundationModels serves only as a macOS 26 SDK availability check.
        #if compiler(>=6.2) && canImport(FoundationModels)
        if #available(macOS 26.0, *), dictation != false {
            let installed = await DictationTranscriber.installedLocales
            if let tag = SkyDipLanguages.match(locale, among: installed.map(\.identifier).sorted()),
               let match = installed.first(where: { $0.identifier == tag }) {
                return { AnalyzerRecognition(locale: match, hints: hints(name: name, vocabulary: vocabulary), dictation: true,
                                             shortForm: shortForm, report: $0) }
            }
            if dictation == true { return nil }
        }
        if #available(macOS 26.0, *), SpeechTranscriber.isAvailable {
            let installed = await SpeechTranscriber.installedLocales
            if let tag = SkyDipLanguages.match(locale, among: installed.map(\.identifier).sorted()),
               let match = installed.first(where: { $0.identifier == tag }) {
                return { AnalyzerRecognition(locale: match, hints: hints(name: name, vocabulary: vocabulary), report: $0) }
            }
        }
        #endif
        return nil
    }

    private static func localFallback(locale: Locale, name: String, vocabulary: String) async throws -> Factory {
        let supported = SFSpeechRecognizer.supportedLocales().map(\.identifier).sorted()
        guard let tag = SkyDipLanguages.match(locale, among: supported),
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: tag)),
              recognizer.supportsOnDeviceRecognition else {
            throw SpeechFailure("On-device recognition for \(locale.identifier) is unavailable. Check dictation languages in System Settings → Keyboard.")
        }
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            try requireUsageDescription("NSSpeechRecognitionUsageDescription")
            await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { _ in continuation.resume() }
            }
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw SpeechFailure("Allow speech recognition in System Settings → Privacy & Security → Speech Recognition.")
        }
        guard recognizer.isAvailable else { throw SpeechFailure("On-device speech recognition is unavailable.") }
        return { LegacyRecognition(recognizer: recognizer, hints: hints(name: name, vocabulary: vocabulary), report: $0) }
    }
}

private struct SpeechFailure: LocalizedError {
    let errorDescription: String?
    init(_ description: String) { errorDescription = description }
}

// Measure 10 ms windows independently of tap size. A brief attack rejects
// isolated clicks. Hysteresis keeps quiet consonants in the current utterance.
struct SkyDipSpeechGate {
    private var noise: Float = 0.001
    private var attack = 0
    private var softAttack = 0
    private(set) var active = false
    private(set) var quietFrames = 0

    mutating func resetSpeech() {
        active = false
        attack = 0
        softAttack = 0
        quietFrames = 0
    }

    mutating func measure(_ samples: UnsafePointer<Int16>, count: Int, quiet: Bool = false) -> Float {
        var peak: Float = 0
        for offset in stride(from: 0, to: count, by: 160) {
            let n = min(count - offset, 160)
            var energy: Float = 0
            for i in offset..<(offset + n) {
                let x = Float(samples[i]) / 32768
                energy += x * x
            }
            let rms = sqrt(energy / Float(n))
            peak = max(peak, rms)
            if active {
                quietFrames = rms > max(quiet ? 0.0016 : 0.003, noise * 2) ? 0 : quietFrames + n
            } else if rms > max(0.006, noise * 3) {
                attack += n
                active = attack >= 320
            } else if quiet && rms > max(0.0022, noise * 3.5) {
                // A much longer sustained attack is required for soft input.
                // The unamplified ambient estimate still has to be exceeded.
                attack = 0
                softAttack += n
                active = softAttack >= 960
            } else {
                attack = 0
                softAttack = 0
                noise += 0.04 * (rms - noise)
            }
        }
        return min(1, peak * 8)
    }
}

/// The converter owns this mono buffer. Use one slowly recovering gain
/// envelope, with a peak ceiling measured before amplification. This adds
/// no lookahead frames and preserves loud blocks and their transients.
struct SkyDipSoftInput {
    private var gain: Float = 10
    mutating func process(_ samples: UnsafeMutablePointer<Int16>, count: Int) {
        guard count > 0 else { return }
        var peak = 0
        for i in 0..<count { peak = max(peak, abs(Int(samples[i]))) }
        let wanted = min(10, max(1, 5_400 / Float(max(1, peak))))
        gain = min(wanted, gain + (wanted - gain) * min(1, Float(count) / 3_200))
        guard peak > 0, gain > 1 else { return }
        for i in 0..<count { samples[i] = Int16(Float(samples[i]) * gain) }
    }
}

// The converter lives on the tap's serial callback, never on the UI thread.
// Always return a new buffer because AVAudioEngine owns and reuses tap storage.
final class SkyDipSpeechConverter {
    static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                      channels: 1, interleaved: true)!
    private var converter: AVAudioConverter?

    func convert(_ source: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer? {
        let format = source.format
        guard source.frameLength > 0 else { return nil }
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw SpeechFailure("The microphone input format changed.")
        }
        if converter?.inputFormat != format {
            converter = AVAudioConverter(from: format, to: Self.format)
            converter?.primeMethod = .none
            converter?.downmix = format.channelCount > 1
        }
        let frames = ceil(Double(source.frameLength) * Self.format.sampleRate / format.sampleRate)
        guard let converter,
              let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(frames) + 32) else {
            throw SpeechFailure("Unsupported microphone format.")
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, state in
            if supplied {
                state.pointee = .noDataNow
                return nil
            }
            supplied = true
            state.pointee = .haveData
            return source
        }
        if let error { throw error }
        guard status != .error else { throw SpeechFailure("Microphone conversion failed.") }
        return output.frameLength == 0 ? nil : output
    }
}

private final class SkyDipMicrophone {
    private let engine = AVAudioEngine()
    private var observer: NSObjectProtocol?
    struct Block {
        let audio: AVAudioPCMBuffer
        let end: TimeInterval
    }
    private let continuation: AsyncThrowingStream<Block, Error>.Continuation
    let buffers: AsyncThrowingStream<Block, Error>

    init(uid: String) throws {
        guard MicCaptureEngine.systemHasDefaultAudioInputDevice() else {
            throw SpeechFailure("Select a microphone in System Settings → Sound → Input.")
        }
        (buffers, continuation) = AsyncThrowingStream.makeStream(bufferingPolicy: .bufferingOldest(32))
        let input = engine.inputNode
        guard SkyDipMicrophoneRoute.bind(uid, to: input) else {
            throw SpeechFailure("Reconnect the selected microphone or change Settings → Voice → Input.")
        }
        let format = input.outputFormat(forBus: 0)
        let hardware = input.inputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0,
              format.sampleRate > 0, format.channelCount > 0 else {
            throw SpeechFailure("The selected microphone has no audio input.")
        }
        let converter = SkyDipSpeechConverter()
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate * 0.02),
                         format: nil) { [continuation] buffer, when in
            let end = when.isHostTimeValid
                ? AVAudioTime.seconds(forHostTime: when.hostTime) + Double(buffer.frameLength) / buffer.format.sampleRate
                : ProcessInfo.processInfo.systemUptime
            do {
                if let block = try converter.convert(buffer),
                   case .dropped = continuation.yield(Block(audio: block, end: end)) {
                    continuation.finish(throwing: SpeechFailure("Microphone input fell behind. Please try again."))
                }
            } catch {
                continuation.finish(throwing: error)
            }
        }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                            object: engine, queue: nil) { [continuation] _ in
            continuation.finish()
        }
        do {
            try engine.start()
            guard SkyDipMicrophoneRoute.matches(uid, on: input) else {
                throw SpeechFailure("The selected microphone changed. Check Settings → Voice → Input.")
            }
        } catch {
            close()
            throw error
        }
    }

    func close() {
        guard let observer else { return }
        NotificationCenter.default.removeObserver(observer)
        self.observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        continuation.finish()
    }

    deinit { close() }
}

enum SkyDipSpeechEvent {
    case reference(TimeInterval)
    case partial(String)
    case finished(String)
    case failed(String)
}

@MainActor
protocol SkyDipRecognition: AnyObject {
    func append(_ buffer: AVAudioPCMBuffer) -> Bool
    func checkpoint()
    func finish()
    func cancel()
}

@MainActor
private final class LegacyRecognition: SkyDipRecognition {
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private let task: SFSpeechRecognitionTask

    init(recognizer: SFSpeechRecognizer, hints: [String], report: @escaping SkyDipSpeech.Report) {
        request.requiresOnDeviceRecognition = true
        request.contextualStrings = hints
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        task = recognizer.recognitionTask(with: request) { result, error in
            let event: SkyDipSpeechEvent
            var anchor: TimeInterval?
            if let result {
                if result.isFinal, let segment = result.bestTranscription.segments.first(where: {
                    SkyDipSpeechTranscript.refersToPointer($0.substring)
                }) { anchor = segment.timestamp + segment.duration / 2 }
                let text = result.bestTranscription.formattedString
                event = result.isFinal ? .finished(text) : .partial(text)
            } else if let error {
                event = .failed(error.localizedDescription)
            } else {
                return
            }
            Task { @MainActor [anchor] in
                if let anchor { report(.reference(anchor)) }
                report(event)
            }
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) -> Bool {
        request.append(buffer)
        return true
    }

    func checkpoint() {}
    func finish() { request.endAudio() }
    func cancel() { task.cancel() }
}

/// Results revise the same time range repeatedly. Keep distinct segments, and
/// never promote an unconfirmed preview to command text when the stream closes.
struct SkyDipSpeechTranscript {
    private struct Segment {
        var range: CMTimeRange
        var text: String
        var final: Bool
        var reference: TimeInterval?
    }
    static func refersToPointer(_ text: String) -> Bool {
        ["that", "this", "here", "there", "above", "below"].contains(text.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted))
    }
    private var parts: [Segment] = []

    mutating func update(range: CMTimeRange, text: String, final: Bool, reference: TimeInterval? = nil) {
        func overlaps(_ part: Segment) -> Bool {
            part.range.start == range.start || !part.range.intersection(range).isEmpty
        }
        if !final, parts.contains(where: { $0.final && overlaps($0) }) { return }
        parts.removeAll(where: overlaps)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            parts.append(Segment(range: range, text: trimmed, final: final, reference: reference))
            parts.sort { $0.range.start < $1.range.start }
        }
    }

    var reference: TimeInterval? { parts.filter(\.final).compactMap(\.reference).first }
    var preview: String { parts.map(\.text).joined(separator: " ") }
    var final: String { parts.allSatisfy(\.final) ? preview : "" }
}

#if compiler(>=6.2) && canImport(FoundationModels)
@available(macOS 26.0, *)
@MainActor
private final class AnalyzerRecognition: SkyDipRecognition {
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let results: Task<Void, Never>
    private let report: SkyDipSpeech.Report
    private var frames: Int64 = 0

    init(locale: Locale, hints: [String], dictation: Bool = false, shortForm: Bool = false,
         report: @escaping SkyDipSpeech.Report) {
        self.report = report
        typealias Receiver = @MainActor (CMTimeRange, AttributedString, Bool, [AttributedString]) -> Void
        let consume: @MainActor (@escaping Receiver) async throws -> Void
        let module: any SpeechModule
        if dictation {
            let contentHints: Set<DictationTranscriber.ContentHint> = shortForm ? [.shortForm] : []
            let recognizer = DictationTranscriber(locale: locale, contentHints: contentHints, transcriptionOptions: [],
                reportingOptions: [.volatileResults, .alternativeTranscriptions], attributeOptions: [.audioTimeRange])
            module = recognizer
            consume = { receive in
                for try await result in recognizer.results {
                    try Task.checkCancellation()
                    receive(result.range, result.text, result.isFinal, result.alternatives)
                }
            }
        } else {
            let recognizer = SpeechTranscriber(locale: locale, preset: .timeIndexedProgressiveTranscription)
            module = recognizer
            consume = { receive in
                for try await result in recognizer.results {
                    try Task.checkCancellation()
                    receive(result.range, result.text, result.isFinal, [])
                }
            }
        }
        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .bufferingOldest(128))
        input = continuation
        let context = AnalysisContext()
        context.contextualStrings[.general] = hints
        analyzer = SpeechAnalyzer(inputSequence: stream, modules: [module],
                                  options: .init(priority: .userInitiated, modelRetention: .lingering),
                                  analysisContext: context)
        results = Task {
            do {
                var transcript = SkyDipSpeechTranscript()
                try await consume { interval, text, final, alternatives in
                    guard !Task.isCancelled else { return }
                    var reference: TimeInterval?
                    if final {
                        for run in text.runs {
                            guard let range = run.audioTimeRange,
                                  SkyDipSpeechTranscript.refersToPointer(String(text[run.range].characters))
                            else { continue }
                            reference = range.start.seconds + range.duration.seconds / 2
                            break
                        }
                    }
                    let best = String(text.characters)
                    let selected = final ? SkyDipSpeech.preferred(best,
                        alternatives: alternatives.map { String($0.characters) }) : best
                    transcript.update(range: interval, text: selected, final: final, reference: reference)
                    report(.partial(transcript.preview))
                }
                if !Task.isCancelled {
                    if let reference = transcript.reference { report(.reference(reference)) }
                    report(.finished(transcript.final))
                }
            } catch {
                if !Task.isCancelled { report(.failed(error.localizedDescription)) }
            }
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) -> Bool {
        frames += Int64(buffer.frameLength)
        if case .enqueued = input.yield(AnalyzerInput(buffer: buffer)) { return true }
        return false
    }

    func checkpoint() {
        let end = CMTime(value: frames, timescale: 16_000)
        Task { [analyzer] in try? await analyzer.finalize(through: end) }
    }

    func finish() {
        input.finish()
        Task { [analyzer, report] in
            do {
                try await analyzer.finalizeAndFinishThroughEndOfInput()
            } catch {
                report(.failed(error.localizedDescription))
            }
        }
    }

    func cancel() {
        results.cancel()
        input.finish()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }
}
#endif
