import AVFoundation
import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

/// File-only replay of public human speech. No Desk, microphone, network or
/// input executor. References are never supplied to either recognizer.
@MainActor @Suite(.serialized)
struct SkyDipWhisperTests {
    struct Clip: Decodable { let id: Int; let reference: String; let pcm: Data }

    nonisolated static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    nonisolated static func distance(_ a: [String], _ b: [String]) -> Int {
        var row = Array(0...b.count)
        for (i, w) in a.enumerated() {
            var next = [i + 1]
            for (j, z) in b.enumerated() {
                next.append(min(next[j]+1, row[j+1]+1, row[j] + (z == w ? 0 : 1)))
            }
            row = next
        }
        return row[b.count]
    }

    @Test func missingClipsCountAsEveryWordLost() {
        let words = Self.words("a quiet request.")
        #expect(Self.distance(words, []) == 3)
        #expect(Self.distance(words, Self.words("A quiet REQUEST")) == 0)
        #expect(Self.distance(words, Self.words("a question")) == 2)
        #expect(!Self.complete(expected: 18, comparisons: 18, missing: [0, 1]))
        #expect(!Self.complete(expected: 18, comparisons: 17, missing: [0, 0]))
        #expect(Self.complete(expected: 18, comparisons: 18, missing: [0, 0]))
    }

    @Test func edgeContextNeverTrimsTheUsersAudio() {
        let input = Data(repeating: 67, count: 16_000)
        let result = SkyDipVoicePack.edgeContext(input)
        #expect(result.count == input.count + 280 * 32)
        #expect(result.prefix(160 * 32).allSatisfy { $0 == 0 })
        #expect(result.suffix(120 * 32).allSatisfy { $0 == 0 })
        #expect(result.dropFirst(160 * 32).prefix(input.count) == input)
        let full = Data(repeating: 42, count: SkyDipVoicePack.maxBytes)
        #expect(SkyDipVoicePack.edgeContext(full) == full)
        #expect(SkyDipVoicePack.edgeContext(Data()).isEmpty)
    }

    nonisolated static func complete(expected: Int, comparisons: Int, missing: [Int]) -> Bool {
        expected > 0 && comparisons == expected && missing == [0, 0]
    }

    static nonisolated let enabled = ProcessInfo.processInfo.environment["SKYDIP_WHISPERS"] != nil

    @Test(.enabled(if: enabled))
    func pairedReplay() async throws {
        let env = ProcessInfo.processInfo.environment
        let file = URL(fileURLWithPath: try #require(env["SKYDIP_WHISPERS"]))
        let input = try JSONDecoder().decode([Clip].self, from: Data(contentsOf: file))
        let reserved = env["SKYDIP_RESERVED"] == "1"
        let expected = Set((0..<96).filter { ($0 % 4 != 0) == reserved })
        try #require(Set(input.map(\.id)) == expected && input.count == expected.count)
        try await replay(input, name: "", personal: false)
    }

    static nonisolated let allowSamples = ProcessInfo.processInfo.environment["SKYDIP_SCORE_SAMPLES"] == "1"

    /// Opt-in local scoring only. The fixture ID is not a transcript. Never
    /// supply reference sentences or the name of the fixture to a recognizer.
    @Test(.enabled(if: allowSamples))
    func recordedHolds() async throws {
        try await replay(savedHolds(), name: NSFullUserName(), personal: true)
    }

    private func savedHolds() throws -> [Clip] {
        let env = ProcessInfo.processInfo.environment
        guard let source = env["SKYDIP_SAMPLES"] else { throw SkyDipBlock.invalid }
        let file = URL(fileURLWithPath: source).standardizedFileURL
        let directory = file.deletingLastPathComponent()
        let store = VoiceSampleStore(directory: directory)
        guard directory.lastPathComponent == "VoiceSamples",
              try store.saved().contains(file),
              (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 10_000_000
        else { throw SkyDipBlock.invalid }
        let rows = try JSONDecoder().decode([VoiceSample].self, from: Data(contentsOf: file))
        guard (1...32).contains(rows.count), rows.enumerated().allSatisfy({ index, sample in
            sample.id == index && (8_000...256_000).contains(sample.audio.count) &&
                sample.audio.count.isMultiple(of: 2) && (1...140).contains(sample.prompt.count)
        }) else { throw SkyDipBlock.invalid }
        return rows.map { Clip(id: $0.id, reference: $0.prompt, pcm: $0.audio) }
    }

    /// Feed held clips through the normal endpoint detector too. Each clip
    /// starts muted with 300 ms of digital silence. It ends with 1.4 s of
    /// silence. Never call finish() on a continuous request. Separate an
    /// empty result and an unwanted split from a single wrong transcript.
    @Test(.enabled(if: allowSamples && ProcessInfo.processInfo.environment["SKYDIP_ORDINARY_MODE"] != nil))
    func ordinarySpeech() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SKYDIP_LOCAL_ONLY"] == "1",
              let mode = env["SKYDIP_ORDINARY_MODE"], ["hold", "handsfree", "quiet"].contains(mode)
        else { throw SkyDipBlock.invalid }
        let hold = mode == "hold", clips = try savedHolds()
        let factory = try #require(await SkyDipSpeech.installedAnalyzer(name: NSFullUserName()))
        let candidate = try SkyDipVoiceMatrix.voicePack()
        let verifier = try #require(candidate)
        let speech = SkyDipSpeech()
        defer { speech.stop(); speech.unloadVoicePack() }
        if mode == "quiet" {
            guard let path = env["SKYDIP_MATRIX_QUIET_ROOT"] else { throw SkyDipBlock.invalid }
            speech.checker = try #require(SkyDipVoicePack(quiet: URL(fileURLWithPath: path),
                vocabulary: SkyDipSpeech.desktopTerms(name: NSFullUserName(), vocabulary: "")))
            speech.navigationChecker = verifier
            speech.compareContinuous = true
        } else { speech.checker = verifier }
        speech.boostQuietSpeech = true
        var total = 0, errors = 0, absent = 0, split = 0, exact = 0, equivalent = 0
        var failures = 0, leading = 0, trailing = 0, gate = 0, ambiguous = 0
        var quietErrors = 0, quietExact = 0, quietMissing = 0, declined = 0
        for clip in clips {
            var finals = [String](), failed = false, detected = false
            var quietReads = [String](), received = false
            if mode == "quiet" {
                speech.onComparison = { pair in
                    received = true
                    quietReads.append(pair.second ?? "")
                    if case .route(let line) = WhisperRouting(pair) { finals.append(line) }
                    else { declined += 1 }
                }
            }
            speech.onError = { _ in failed = true }
            speech.onActivity = { detected = true }
            speech.onText = { if $1 { finals.append($0) } }
            speech.beginReplay(pushToTalk: hold, factory: factory)
            var frames = [Int16](repeating: 0, count: 4800)
            frames.append(contentsOf: clip.pcm.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) })
            if !hold { frames.append(contentsOf: repeatElement(0, count: 22400)) }
            let start = ContinuousClock.now
            for offset in stride(from: 0, to: frames.count, by: 320) {
                let count = min(320, frames.count - offset)
                let audio = try #require(AVAudioPCMBuffer(pcmFormat: SkyDipSpeechConverter.format, frameCapacity: 320))
                audio.frameLength = AVAudioFrameCount(count)
                let pcm = try #require(audio.int16ChannelData?[0])
                frames.withUnsafeBufferPointer { pcm.update(from: $0.baseAddress! + offset, count: count) }
                try await Task.sleep(until: start.advanced(by: .seconds(Double(offset + count) / 16000)), clock: .continuous)
                speech.consume(audio)
                if failed { break }
            }
            if hold { speech.finish() }
            for _ in 0..<400 where finals.isEmpty && !received && !failed && detected {
                try await Task.sleep(for: .milliseconds(10))
            }
            speech.stop()
            let reference = Self.words(clip.reference)
            let quietWords = Self.words(quietReads.joined(separator: " "))
            if quietWords.isEmpty { quietMissing += 1 }
            if quietReads.count == 1 && quietWords == reference { quietExact += 1 }
            quietErrors += Self.distance(reference, quietWords)
            let text = finals.joined(separator: " ")
            let actual = Self.words(text)
            if failed { failures += 1 }
            if !detected { gate += 1 }
            if max(finals.count, quietReads.count) > 1 { split += 1 }
            if actual.isEmpty { absent += 1 }
            if reference.first != actual.first { leading += 1 }
            if reference.last != actual.last { trailing += 1 }
            if SkyDipSpeech.suggestedTab(for: text) != nil { ambiguous += 1 }
            total += reference.count
            errors += Self.distance(reference, actual)
            if !failed && finals.count == 1 && quietReads.count <= 1 {
                if reference == actual { exact += 1 }
                else if Self.matchingAction(clip.reference, text) { equivalent += 1 }
            }
        }
        print("ordinary_result mode=\(mode) n=\(clips.count) words=\(total) errors=\(errors) exact=\(exact) sameAction=\(equivalent) missing=\(absent) split=\(split) first=\(leading) last=\(trailing) inactive=\(gate) uncertainTab=\(ambiguous) failed=\(failures)")
        if mode == "quiet" {
            print("quiet_result n=\(clips.count) errors=\(quietErrors) exact=\(quietExact) missing=\(quietMissing) declined=\(declined)")
        }
        #expect(failures == 0)
    }

    private func replay(_ input: [Clip], name: String, personal: Bool) async throws {
        let env = ProcessInfo.processInfo.environment
        let factory = try #require(await SkyDipSpeech.installedAnalyzer(locale: Locale(identifier: "en-US"),
                                   name: name, dictation: nil, shortForm: false))
        let installed: SkyDipVoicePack?
        if let path = env["SKYDIP_MATRIX_QUIET_ROOT"] {
            installed = SkyDipVoicePack(quiet: URL(fileURLWithPath: path),
                vocabulary: SkyDipSpeech.desktopTerms(name: name, vocabulary: ""))
        } else {
            installed = try SkyDipVoiceMatrix.voicePack()
        }
        let pack = try #require(installed)
        defer { pack.retire(immediate: true) }
        // Optional matched diagnostic. The third recognizer uses the same
        // saved bytes after release timing has stopped. Never run a command.
        let compareThree = personal && env["SKYDIP_COMPARE_THREE"] == "1"
        let third = compareThree ? try SkyDipVoiceMatrix.voicePack() : nil
        if compareThree { try #require(third != nil && pack.engine == .qwen) }
        defer { third?.retire(immediate: true) }
        let speech = SkyDipSpeech()
        if personal, !compareThree, pack.engine == .qwen {
            speech.navigationChecker = try SkyDipVoiceMatrix.voicePack()
        }
        defer { speech.unloadVoicePack() }
        speech.boostQuietSpeech = true
        speech.compareHeld = true
        var totals = [Int](repeating: 0, count: 2), exact = totals, absent = totals
        var words = 0, joint = 0, agreed = 0, wrongAgreement = 0, settled = 0
        var routed = 0, literal = 0, equivalent = 0, review = 0, conflicting = 0
        var delay = [Int](), initial = [0, 0], terminal = [0, 0], bothExact = 0
        let realTime = env["SKYDIP_WHISPERS_REALTIME"] == "1"
        for clip in input {
            guard !clip.pcm.isEmpty, clip.pcm.count <= (personal ? 256_000 : 240_000),
                  clip.pcm.count.isMultiple(of: 2) else { throw SkyDipBlock.invalid }
            let samples = clip.pcm.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            var heard: SkyDipSpeechChoice?, done = false, errored = false
            speech.checker = pack
            speech.onComparison = { heard = $0; done = true }
            speech.onText = { _, final in if final { errored = true; done = true } }
            speech.onError = { _ in errored = true; done = true }
            speech.onEmptyUtterance = { done = true }
            speech.beginReplay(pushToTalk: true, factory: factory)
            let start = ContinuousClock.now
            for offset in stride(from: 0, to: samples.count, by: 320) {
                let count = min(320, samples.count - offset)
                let block = try #require(AVAudioPCMBuffer(pcmFormat: SkyDipSpeechConverter.format,
                                                          frameCapacity: AVAudioFrameCount(count)))
                block.frameLength = block.frameCapacity
                let dest = try #require(block.int16ChannelData?[0])
                samples.withUnsafeBufferPointer { buf in dest.update(from: buf.baseAddress! + offset, count: count) }
                if realTime {
                    try await Task.sleep(until: start.advanced(by: .seconds(Double(offset + count) / 16000)), clock: .continuous)
                } else {
                    try await Task.sleep(for: .milliseconds(2))
                }
                speech.consume(block)
                if done { break }
            }
            let released = ContinuousClock.now
            speech.finish()
            for _ in 0..<500 where !done { try await Task.sleep(for: .milliseconds(10)) }
            let latency = released.duration(to: .now).components
            let elapsed = Int(latency.seconds) * 1000 + Int(latency.attoseconds / 1_000_000_000_000_000)
            delay.append(elapsed)
            speech.stop()
            let selected = personal ? heard.map { WhisperRouting($0) } : nil
            var thirdText: String?
            if let third {
                thirdText = await withCheckedContinuation { continuation in
                    if !third.decode(clip.pcm, reply: { continuation.resume(returning: $0) }) {
                        continuation.resume(returning: nil)
                    }
                }
            }
            let reference = Self.words(clip.reference)
            var missed = [Int]()
            for (index, text) in [heard?.apple, heard?.second].enumerated() {
                let actual = Self.words(text ?? "")
                let errors = Self.distance(reference, actual)
                if actual.isEmpty { absent[index] += 1 }
                if actual.first != reference.first { initial[index] += 1 }
                if actual.last != reference.last { terminal[index] += 1 }
                if errors == 0 { exact[index] += 1 }
                totals[index] += errors
                missed.append(errors)
            }
            if missed.contains(0) { joint += 1 }
            if missed == [0, 0] { bothExact += 1 }
            if heard?.agree == true {
                agreed += 1
                if !missed.contains(0) { wrongAgreement += 1 }
            }
            if let decision = selected {
                // Neither the decision nor a recognizer sees a reference.
                switch decision {
                case .route(let text):
                    routed += 1
                    if Self.words(text) == reference {
                        literal += 1
                    } else if Self.matchingAction(clip.reference, text) {
                        equivalent += 1
                    } else {
                        conflicting += 1
                    }
                default: review += 1
                }
                if personal, env["SKYDIP_SCORE_INTENT"] == "1", let heard {
                    // Keep all text in this process. The decision has already been
                    // made. Only numeric error and route codes leave the test.
                    let codes = [heard.apple, heard.second ?? ""].map { value -> [Int] in
                        let normalized = SkyDipIntent.canonical(value)
                        let tokens = Self.words(normalized)
                        let kind: Int
                        switch VoiceReadback(value).kind {
                        case .command: kind = 1
                        case .dictation: kind = 2
                        case .plan: kind = 3
                        case .clarify: kind = 4
                        case .answer: kind = 5
                        case .refusal: kind = 6
                        case .protectedAction: kind = 7
                        case .reasoning: kind = 8
                        case .stop: kind = 9
                        }
                        return [kind, normalized.contains("?") ? 1 : 0, tokens.first == reference.first ? 1 : 0,
                                tokens.last == reference.last ? 1 : 0, SkyDipIntent.startsAction(normalized) ? 1 : 0,
                                Self.matchingAction(clip.reference, value) ? 1 : 0]
                    }
                    let pick: Int
                    if case .route(let text) = decision { pick = text == heard.apple ? 1 : 2 }
                    else { pick = 0 }
                    print("scoreIntent id=\(clip.id) errors=\(missed) route=\(codes[0]) other=\(codes[1]) pick=\(pick)")
                }
                if compareThree, let heard {
                    let variants = [heard.apple, heard.second ?? "", thirdText ?? ""]
                    let distance = variants.map { Self.distance(reference, Self.words($0)) }
                    let equal = variants.map { Self.matchingAction(clip.reference, $0) ? 1 : 0 }
                    let pairwise = [(0, 1), (0, 2), (1, 2)].map {
                        Self.distance(Self.words(variants[$0.0]), Self.words(variants[$0.1]))
                    }
                    let first = variants.map { Self.words($0).first == reference.first ? 1 : 0 }
                    let last = variants.map { Self.words($0).last == reference.last ? 1 : 0 }
                    let recognized = variants.map { VoiceReadback($0).kind == .command ? 1 : 0 }
                    let routed: Int
                    if case .route(let text) = decision { routed = text == heard.apple ? 1 : 2 }
                    else { routed = 0 }
                    print("score3 id=\(clip.id) errors=\(distance) equal=\(equal) pair=\(pairwise) first=\(first) last=\(last) direct=\(recognized) picked=\(routed)")
                }
            }
            if heard?.engine == pack.engine { settled += 1 }
            words += reference.count
            if !personal {
                print("whisper id=\(clip.id) words=\(reference.count) apple=\(missed[0]) other=\(missed[1]) release_ms=\(elapsed) failed=\(errored || !done)")
            } else {
                print("sample id=\(clip.id) apple=\(missed[0]) other=\(missed[1]) release_ms=\(elapsed) failed=\(errored || !done)")
            }
            #expect(!errored && done)
        }
        print("whisper_result n=\(input.count) realtime=\(realTime) words=\(words) errors=\(totals) exact=\(exact) missing=\(absent) eitherExact=\(joint) agreed=\(agreed) wrongAgreement=\(wrongAgreement)")
        let warm = delay.dropFirst().sorted()
        if personal {
            print("whisper_routing n=\(input.count) routed=\(routed) exactWords=\(literal) sameAction=\(equivalent) clarifyOrStop=\(review) unmatched=\(conflicting)")
            #expect(routed + review == input.count)
        }
        func percentile(_ p: Double) -> Int {
            warm.isEmpty ? -1 : warm[Int(ceil(Double(warm.count) * p)) - 1]
        }
        print("whisper_timing cold=\(delay.first ?? -1) warm_n=\(warm.count) p50=\(percentile(0.5)) p95=\(percentile(0.95)) max=\(warm.last ?? -1) first=\(initial) last=\(terminal) bothExact=\(bothExact)")
        // A complete replay says nothing about accuracy. Preserve raw scores,
        // but fail the check if even one recognizer missed an entire hold.
        #expect(Self.complete(expected: input.count, comparisons: settled, missing: absent))
    }

    static func matchingAction(_ expected: String, _ heard: String) -> Bool {
        let reference = SkyDipIntent.canonical(expected)
        let request = SkyDipIntent.canonical(heard)
        if let command = SkyDipCommand.parse(reference) {
            if case .blocked = command { return false }
            return command == SkyDipCommand.parse(request)
        }
        guard let plan = try? SkyDipIntent.plan(reference), !plan.isEmpty else { return false }
        return plan == (try? SkyDipIntent.plan(request))
    }
}
