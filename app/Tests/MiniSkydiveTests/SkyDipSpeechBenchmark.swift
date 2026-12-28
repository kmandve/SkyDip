import AppKit
import AVFoundation
import Foundation
import Testing
@testable import MiniSkydiveKit

/// Opt in with SKYDIP_SPEECH_BENCHMARK=10 swift test --filter SkyDipSpeechBenchmark
/// For voice through verified AppKit pixels, run with SKYDIP_SPEECH_TAB_BENCHMARK=30.
/// Synthetic files and offscreen views only. No desktop events, capture or playback.
@MainActor
@Suite(.serialized)
struct SkyDipSpeechBenchmark {
    private nonisolated static let runs = Int(ProcessInfo.processInfo.environment["SKYDIP_SPEECH_BENCHMARK"] ?? "") ?? 0
    private nonisolated static let tabRuns = Int(ProcessInfo.processInfo.environment["SKYDIP_SPEECH_TAB_BENCHMARK"] ?? "") ?? 0

    @Test(.enabled(if: runs > 0))
    func pacedCommands() async throws {
        try await measure(runs: Self.runs, tab: nil)
    }

    @Test(.enabled(if: tabRuns > 0))
    func speechToVerifiedTab() async throws {
        _ = NSApplication.shared
        try await measure(runs: Self.tabRuns, tab: TabFixture())
    }

    private func measure(runs: Int, tab: TabFixture?) async throws {
        let factory = try #require(await SkyDipSpeech.installedAnalyzer(), "An installed English SpeechTranscriber is required")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let commands: [(String, String, String, SkyDipCommand?)] = [
            ("short", "Next tab", "next tab", SkyDipCommand.nextTab),
            ("switch", "Switch a tab", "switch a tab", SkyDipCommand.nextTab),
            ("correction", "Open Chrome [[slnc 240]] actually Safari", "open chrome actually safari",
             SkyDipCommand.openApp("com.apple.Safari")),
            ("reference", "Select that one", "select that one", nil)
        ]
        let warmups = tab == nil ? 0 : 3
        for (name, words, expected, command) in commands where tab == nil || name == "short" {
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
            let first = try #require((0..<Int(pcm.frameLength)).first { abs(samples[$0]) > 0.005 })
            let last = try #require((0..<Int(pcm.frameLength)).last { abs(samples[$0]) > 0.005 })
            let rate = pcm.format.sampleRate
            let blockSize = Int(rate * 0.020)
            let block = try #require(AVAudioPCMBuffer(pcmFormat: pcm.format, frameCapacity: AVAudioFrameCount(blockSize)))
            block.frameLength = block.frameCapacity
            let dst = try #require(block.floatChannelData?[0])
            var timings: [Double] = []
            var verified: [Double] = []
            var errors = 0
            for run in (1 - warmups)...runs {
                if let tab { try #require(tab.reset(), "Initial tab was not red") }
                let speech = SkyDipSpeech()
                let converter = SkyDipSpeechConverter()
                speech.beginReplay(pushToTalk: false, factory: factory)
                var finals: [String] = []
                var failures: [String] = []
                var activities = 0
                var finalTime: Double?
                var change: Task<Double?, Never>?
                // Offset capture time so using callback arrival instead of the
                // audio host timestamp cannot accidentally pass this check.
                let fileOrigin = ProcessInfo.processInfo.systemUptime - 2
                var references: [TimeInterval] = []
                let start = ContinuousClock.now
                let end = start.advanced(by: .seconds(0.4 + Double(last + 1) / rate))
                func nowMS() -> Double {
                    let d = end.duration(to: .now).components
                    return Double(d.seconds) * 1000 + Double(d.attoseconds) / 1e15
                }
                speech.onActivity = { activities += 1 }
                speech.onError = { failures.append($0) }
                speech.onReference = { time in
                    #expect(finals.isEmpty)
                    references.append(time - fileOrigin)
                }
                speech.onText = { text, final in
                    if run == 1 && tab == nil { print("\(name) \(Int(nowMS())) ms final=\(final) \(text)") }
                    if final {
                        finals.append(text)
                        guard finals.count == 1 else { return }
                        finalTime = nowMS()
                        // Start work in the callback, without waiting for the next audio tick.
                        if let tab, let parsed = SkyDipCommand.parse(text) {
                            change = Task { @MainActor in
                                guard await tab.executeAndVerify(parsed) else { return nil }
                                return nowMS()
                            }
                        }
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
                    if let audio = try converter.convert(block) {
                        speech.consume(audio, blockEnd: fileOrigin + Double(offset + blockSize) / rate)
                    }
                    if !failures.isEmpty || (!finals.isEmpty && nowMS() >= 700) { break }
                }
                speech.stop()
                if name == "reference" {
                    let voiced = (Double(first) / rate)...(Double(last + 1) / rate)
                    print("reference_s=\(references) voiced_s=\(voiced)")
                    #expect(references.count == 1 && references.allSatisfy { voiced.contains($0) })
                } else {
                    #expect(references.isEmpty)
                }
                let verifiedTime = await change?.value
                let normalized = finals.map { $0.lowercased().split { !$0.isLetter }.joined(separator: " ") }
                if normalized != [expected] || finals.map(SkyDipCommand.parse) != [command] ||
                    activities != 1 || !failures.isEmpty || (tab != nil && verifiedTime == nil) {
                    if run > 0 { errors += 1 }
                    else { Issue.record("Warmup \(run) failed") }
                    print("\(name) run \(run) activities=\(activities) finals=\(finals) failures=\(failures)")
                } else if run > 0, let finalTime {
                    timings.append(finalTime)
                    if let verifiedTime { verified.append(verifiedTime) }
                }
            }
            func report(_ label: String, _ times: [Double]) {
                guard !times.isEmpty else { return }
                let sorted = times.sorted()
                let mid = sorted.count / 2
                let median = (sorted[mid] + sorted[(sorted.count - 1) / 2]) / 2
                let p95 = sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1]
                print("\(label) n=\(runs) warmups=\(warmups) median_ms=\(median) p95_ms=\(p95) errors=\(errors) samples_ms=\(times)")
            }
            report("\(name)_voice_to_final", timings)
            report("next_tab_voice_to_verified_bitmap", verified)
            #expect(errors == 0)
            #expect(timings.count == runs)
            if tab != nil { #expect(verified.count == runs) }
        }
    }

    @MainActor
    private final class TabFixture {
        private final class Page: NSView {
            var color = NSColor.red
            override func draw(_ dirtyRect: NSRect) {
                color.setFill()
                NSBezierPath(rect: bounds).fill()
            }
        }

        private let tabs = NSTabView(frame: NSRect(x: 0, y: 0, width: 200, height: 160))
        private let window: NSWindow
        private let target: SkyDipTarget
        private var applied = 0
        private lazy var input = SkyDipInput(observe: { [target] in target }) { [weak self] command, _, active in
            DispatchQueue.main.sync {
                guard let self, active(), command == .nextTab else { return .unavailable }
                self.applied += 1
                self.tabs.selectNextTabViewItem(nil)
                guard self.tabs.selectedTabViewItem === self.tabs.tabViewItem(at: 1) else { return .unconfirmed }
                return SkyDipResult(.verified, "Selected second tab")
            }
        }

        init() {
            target = SkyDipTarget(pid: 1, bundleID: "com.apple.Safari", windowTitle: "Synthetic", bounds: tabs.bounds)
            window = NSWindow(contentRect: tabs.bounds, styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = tabs
            tabs.tabViewType = .noTabsNoBorder
            for color in [NSColor.red, .blue] {
                let page = Page(frame: tabs.bounds)
                page.color = color
                let item = NSTabViewItem(identifier: nil)
                item.view = page
                tabs.addTabViewItem(item)
            }
        }

        func reset() -> Bool {
            input.cancel()
            applied = 0
            tabs.selectTabViewItem(at: 0)
            return matches(0)
        }

        func executeAndVerify(_ command: SkyDipCommand) async -> Bool {
            let result = await input.execute(command, target: target, generation: input.generation)
            return result.verified && applied == 1 && matches(1)
        }

        private func matches(_ index: Int) -> Bool {
            tabs.layoutSubtreeIfNeeded()
            guard !window.isVisible, tabs.selectedTabViewItem === tabs.tabViewItem(at: index),
                  let bitmap = tabs.bitmapImageRepForCachingDisplay(in: tabs.bounds) else { return false }
            tabs.cacheDisplay(in: tabs.bounds, to: bitmap)
            guard let pixel = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB)
            else { return false }
            return index == 0 ? pixel.redComponent > 0.8 && pixel.blueComponent < 0.2
                              : pixel.blueComponent > 0.8 && pixel.redComponent < 0.2
        }
    }
}
