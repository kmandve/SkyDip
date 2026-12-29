import AVFoundation
import Foundation
import Testing
@testable import MiniSkydiveKit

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
        let factory = try #require(await SkyDipSpeech.installedAnalyzer(locale: Locale(identifier: "en-US"),
                                   name: "", dictation: nil, shortForm: false))
        let installed = try SkyDipVoiceMatrix.voicePack()
        let pack = try #require(installed)
        defer { pack.retire(immediate: true) }
        let speech = SkyDipSpeech()
        speech.boostQuietSpeech = true
        speech.compareHeld = true
        var totals = [Int](repeating: 0, count: 2), exact = totals, absent = totals
        var words = 0, joint = 0
        let realTime = env["SKYDIP_WHISPERS_REALTIME"] == "1"
        for clip in input {
            try #require(!clip.pcm.isEmpty && clip.pcm.count <= 240_000 && clip.pcm.count % 2 == 0)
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
            speech.stop()
            let reference = Self.words(clip.reference)
            var missed = [Int]()
            for (index, text) in [heard?.apple, heard?.parakeet].enumerated() {
                let actual = Self.words(text ?? "")
                let errors = Self.distance(reference, actual)
                if actual.isEmpty { absent[index] += 1 }
                if errors == 0 { exact[index] += 1 }
                totals[index] += errors
                missed.append(errors)
            }
            if missed.contains(0) { joint += 1 }
            words += reference.count
            print("whisper id=\(clip.id) words=\(reference.count) apple=\(missed[0]) parakeet=\(missed[1]) release_ms=\(elapsed) failed=\(errored || !done)")
            #expect(!errored && done)
        }
        print("whisper_result n=\(input.count) realtime=\(realTime) words=\(words) errors=\(totals) exact=\(exact) missing=\(absent) eitherExact=\(joint)")
        #expect(absent.max() != input.count)
    }
}
