import AVFoundation
import Foundation
import Testing
@testable import MiniSkydiveKit

/// Opt in with SKYDIP_SPEECH_BENCHMARK=10 swift test --filter SkyDipSpeechBenchmark
/// Generates only synthetic files. No audio device, UI, permission or download path.
@MainActor
struct SkyDipSpeechBenchmark {
    private nonisolated static let runs = Int(ProcessInfo.processInfo.environment["SKYDIP_SPEECH_BENCHMARK"] ?? "") ?? 0

    @Test(.enabled(if: runs > 0))
    func pacedCommands() async throws {
        let factory = try #require(await SkyDipSpeech.installedAnalyzer(), "An installed English SpeechTranscriber is required")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, words, expected, command) in [
            ("short", "Next tab", "next tab", SkyDipCommand.nextTab),
            ("correction", "Open Chrome [[slnc 240]] actually Safari", "open chrome actually safari",
             SkyDipCommand.openApp("com.apple.Safari"))
        ] {
            let url = folder.appendingPathComponent("\(name).aiff")
            let say = Process()
            say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            say.arguments = ["-o", url.path, "-v", "Samantha", words]
            try say.run()
            say.waitUntilExit()
            try #require(say.terminationStatus == 0)
            let file = try AVAudioFile(forReading: url)
            let pcm = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: pcm)
            let samples = try #require(pcm.floatChannelData?[0])
            // Use an independent sample-level reference, not the endpoint detector.
            let last = try #require((0..<Int(pcm.frameLength)).last { abs(samples[$0]) > 0.005 })
            let rate = pcm.format.sampleRate
            let blockSize = Int(rate * 0.020)
            let block = try #require(AVAudioPCMBuffer(pcmFormat: pcm.format, frameCapacity: AVAudioFrameCount(blockSize)))
            block.frameLength = block.frameCapacity
            let dst = try #require(block.floatChannelData?[0])
            var timings: [Double] = []
            var errors = 0
            for run in 1...Self.runs {
                let speech = SkyDipSpeech()
                let converter = SkyDipSpeechConverter()
                speech.beginReplay(pushToTalk: false, factory: factory)
                var finals: [String] = []
                var failures: [String] = []
                var activities = 0
                let start = ContinuousClock.now
                let end = start.advanced(by: .seconds(0.4 + Double(last + 1) / rate))
                func nowMS() -> Double {
                    let d = end.duration(to: .now).components
                    return Double(d.seconds) * 1000 + Double(d.attoseconds) / 1e15
                }
                speech.onActivity = { activities += 1 }
                speech.onError = { failures.append($0) }
                speech.onText = { text, final in
                    if run == 1 { print("\(name) \(Int(nowMS())) ms final=\(final) \(text)") }
                    if final {
                        if finals.isEmpty { timings.append(nowMS()) }
                        finals.append(text)
                    }
                }
                // 400 ms pre-roll, real-time file input and enough trailing zeros
                // to catch a second final, a split correction or a missing endpoint.
                for offset in stride(from: -20 * blockSize, to: Int(pcm.frameLength) + Int(rate * 1.2), by: blockSize) {
                    dst.update(repeating: 0, count: blockSize)
                    if offset >= 0, offset < pcm.frameLength {
                        dst.update(from: samples + offset, count: min(blockSize, Int(pcm.frameLength) - offset))
                    }
                    let due = start.advanced(by: .seconds(0.4 + Double(offset + blockSize) / rate))
                    try await Task.sleep(until: due, clock: .continuous)
                    if let audio = try converter.convert(block) { speech.consume(audio) }
                    if !failures.isEmpty || (!finals.isEmpty && nowMS() >= 700) { break }
                }
                speech.stop()
                let normalized = finals.map { $0.lowercased().split { !$0.isLetter }.joined(separator: " ") }
                if normalized != [expected] || finals.map(SkyDipCommand.parse) != [command] ||
                    activities != 1 || !failures.isEmpty {
                    errors += 1
                    print("\(name) run \(run) activities=\(activities) finals=\(finals) failures=\(failures)")
                }
            }
            timings.sort()
            if !timings.isEmpty {
                let mid = timings.count / 2
                let median = (timings[mid] + timings[(timings.count - 1) / 2]) / 2
                let p95 = timings[Int(ceil(Double(timings.count) * 0.95)) - 1]
                print("\(name) n=\(Self.runs) median=\(Int(median.rounded())) ms p95=\(Int(p95.rounded())) ms errors=\(errors) samples=\(timings.map { Int($0.rounded()) })")
            }
            #expect(errors == 0)
        }
    }
}
