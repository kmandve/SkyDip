import AppKit
import MiniSkydiveKit

/// In-process, unsurfaced AppKit benchmark. The input queue runs the production
/// grammar and cancellation checks, with fixture hooks instead of system events.
@MainActor
enum SkyDipBench {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private struct Samples: Encodable {
        let n: Int
        let errors: Int
        let p50_ms: Double?
        let p95_ms: Double?

        init(_ times: [Double], attempts: Int) {
            let sorted = times.sorted()
            n = attempts
            errors = attempts - sorted.count
            p50_ms = sorted.isEmpty ? nil : (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
            p95_ms = sorted.isEmpty ? nil : sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1]
        }
    }

    private struct Report: Encodable {
        let fixture = "offline AppKit, injected input, offscreen bitmap readback"
        let excludes = ["microphone", "recognition", "external app", "Accessibility IPC", "display refresh"]
        let model_calls = 0
        let warmups = 3
        let next_tab_committed_text_to_verified_bitmap: Samples
        let scroll_twice_committed_text_to_verified_bitmap: Samples
        let stop_text_to_local_generation_invalidated: Samples
        let late_proposals_rejected: Int
        let errors: Int
    }

    private static func elapsed(_ start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    /// Fixed-rate offscreen work for a reproducible thermal and memory smoke
    /// check. No audio, real desktop input, model, account or background service.
    static func sustained(seconds: Int) async throws {
        guard (10...600).contains(seconds) else { throw Failure("Choose 10 to 600 seconds.") }
        let fixture = Fixture()
        let target = SkyDipTarget(pid: 1, bundleID: "com.apple.Safari", windowTitle: "Synthetic",
                                  bounds: fixture.root.bounds)
        let input = SkyDipInput(observe: { target }) { command, _, valid in
            DispatchQueue.main.sync {
                guard valid() else { return SkyDipResult(.cancelled, "Stopped") }
                return fixture.apply(command)
            }
        }
        let start = ProcessInfo.processInfo.systemUptime
        var times = [Double]()
        var thermal = [Int: Int]()
        let interval = 0.1
        for turn in 0..<(10 * seconds) {
            let delta = start + Double(turn) * interval - ProcessInfo.processInfo.systemUptime
            if delta > 0 { try await Task.sleep(for: .seconds(delta)) }
            guard ProcessInfo.processInfo.systemUptime - start < Double(seconds) else { break }
            let state = ProcessInfo.processInfo.thermalState
            thermal[state.rawValue, default: 0] += 1
            guard state != .serious && state != .critical else { throw Failure("Thermal limit reached.") }
            fixture.reset()
            let then = DispatchTime.now().uptimeNanoseconds
            input.cancel()
            for phrase in ["next tab", "scroll down twice"] {
                guard let command = SkyDipCommand.parse(phrase) else { throw Failure("Grammar") }
                let result = await input.execute(command, target: target, generation: input.generation)
                guard result.verified else { throw Failure("Dispatch") }
            }
            guard fixture.applied == 3, fixture.matches(tab: 1, row: 2) else { throw Failure("Readback") }
            times.append(elapsed(then))
        }
        let report = try JSONEncoder().encode(Samples(times, attempts: times.count))
        print("Offscreen tab + scroll pair \(String(decoding: report, as: UTF8.self)) thermal_states=\(thermal)")
    }

    /// Long-running, offscreen work in the same process. Keep the first
    /// failure and every sample count, including gaps caused by sleep.
    static func endurance(seconds: Int) async throws {
        guard SkyDipPolicy.localOnly, (30...3600).contains(seconds) else {
            throw Failure("Use SKYDIP_LOCAL_ONLY=1 with 30 to 3600 seconds.")
        }
        let fixture = Fixture()
        let target = SkyDipTarget(pid: 1, bundleID: "com.apple.Safari", windowTitle: "Fixture", bounds: fixture.root.bounds)
        let input = SkyDipInput(observe: { target }) { command, _, active in
            DispatchQueue.main.sync {
                guard active() else { return SkyDipResult(.cancelled, "Stopped") }
                return fixture.apply(command)
            }
        }
        let started = ContinuousClock.now
        var pairs = [Double](), reasoning = [Double](), recovery = [Double]()
        var lastTick = -1, lateRejected = 0, serious = false, errors = 0
        var thermal = [Int](repeating: 0, count: 4)
        var nextModel = 4, nextRecovery = 14, nextOutput = 60
        let memory = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        var pressure = 0
        memory.setEventHandler {
            pressure += 1
            SkyVision.cancelPrewarm()
            if memory.data.contains(.critical) { serious = true }
        }
        memory.resume()
        defer { memory.cancel() }
        while true {
            try Task.checkCancellation()
            let tick = Int(RequestTrace.milliseconds(started, .now) / 1000)
            guard tick < seconds else { break }
            guard tick > lastTick else {
                try await Task.sleep(until: started.advanced(by: .seconds(lastTick + 1)), clock: .continuous)
                continue
            }
            lastTick = tick
            let state = ProcessInfo.processInfo.thermalState
            guard !serious, state != .serious, state != .critical else { throw Failure("Resource pressure. Stopped.") }
            thermal[min(3, max(state.rawValue, 0))] += 1
            input.cancel()
            fixture.reset()
            let generation = input.generation
            let start = ContinuousClock.now
            for text in ["Switch to the next tab", "Scroll down twice"] {
                guard let command = SkyDipCommand.parse(SkyDipIntent.canonical(text)) else { throw Failure("Grammar") }
                let result = await input.execute(command, target: target, generation: generation)
                guard result.verified else { throw Failure("Dispatch") }
            }
            guard fixture.applied == 3, fixture.matches(tab: 1, row: 2) else { throw Failure("Pixel mismatch") }
            pairs.append(RequestTrace.milliseconds(start, .now))
            input.cancel()
            let late = await input.execute(.nextTab, target: target, generation: generation)
            guard late.status == .cancelled && fixture.applied == 3 else { throw Failure("Late input") }
            lateRejected += 1
            if tick >= nextModel {
                let then = ContinuousClock.now
                do {
                    try await checkReasoning()
                    try await TaskChecks.run(model: true)
                    reasoning.append(RequestTrace.milliseconds(then, .now))
                } catch { errors += 1 }
                nextModel = tick + 180
            } else if tick >= nextRecovery {
                let then = ContinuousClock.now
                try await TaskChecks.run()
                recovery.append(RequestTrace.milliseconds(then, .now))
                nextRecovery = tick + 60
            }
            if tick >= nextOutput {
                print("SKYDIP_INTERVAL \(tick) \(pairs.count) \(lateRejected) \(reasoning.count) \(errors)")
                fflush(stdout)
                nextOutput += 60
            }
        }
        struct Run: Encodable {
            let wallMS: Double
            let pair, models, recovery: Samples
            let thermal: [Int]
            let lateRejected, modelFailures, pressureEvents: Int
        }
        let result = Run(wallMS: RequestTrace.milliseconds(started, .now),
                         pair: Samples(pairs, attempts: pairs.count),
                         models: Samples(reasoning, attempts: reasoning.count + errors),
                         recovery: Samples(recovery, attempts: recovery.count), thermal: thermal,
                         lateRejected: lateRejected, modelFailures: errors, pressureEvents: pressure)
        print("SKYDIP_ENDURANCE \(String(decoding: try JSONEncoder().encode(result), as: UTF8.self))")
        guard errors == 0, pairs.count >= seconds * 8 / 10, !reasoning.isEmpty, !recovery.isEmpty else {
            throw Failure("Incomplete or incorrect mixed workload.")
        }
    }

    static func run(trials: Int) async throws {
        guard (1...1000).contains(trials) else { throw Failure("Choose 1 to 1000 trials.") }
        let fixture = Fixture()
        let target = SkyDipTarget(pid: 1, bundleID: "com.apple.Safari",
                                 windowTitle: "Synthetic", bounds: fixture.root.bounds)
        let input = SkyDipInput(observe: { target }) { command, _, active in
            // execute() always suspends its caller while this serial worker runs.
            DispatchQueue.main.sync {
                guard active() else { return SkyDipResult(.cancelled, "Stopped") }
                return fixture.apply(command)
            }
        }

        var tab = [Double](), scroll = [Double](), stop = [Double]()
        var rejected = 0
        for trial in -3..<trials {
            input.cancel()
            let generation = input.generation
            fixture.reset()
            guard fixture.matches(tab: 0, row: 0) else { throw Failure("Could not render the initial fixture.") }
            let tabStart = DispatchTime.now().uptimeNanoseconds
            guard let next = SkyDipCommand.parse("Next tab.") else { throw Failure("Missing tab command.") }
            let changed = await input.execute(next, target: target, generation: generation)
            let tabOK = changed.verified && fixture.matches(tab: 1, row: 0) && fixture.applied == 1
            let tabElapsed = elapsed(tabStart)
            if trial >= 0 && tabOK { tab.append(tabElapsed) }

            let scrollStart = DispatchTime.now().uptimeNanoseconds
            guard let twice = SkyDipCommand.parse("Scroll down twice.") else { throw Failure("Missing scroll command.") }
            let scrolled = await input.execute(twice, target: target, generation: generation)
            let scrollOK = scrolled.verified && fixture.matches(tab: 1, row: 2) && fixture.applied == 3
            let scrollElapsed = elapsed(scrollStart)
            if trial >= 0 && scrollOK { scroll.append(scrollElapsed) }

            // The synthetic provider can only deliver the old intent after stop.
            // Time the local invalidation separately from awaiting its late reply.
            let (responses, responder) = AsyncStream<SkyDipCommand>.makeStream()
            let delayed = Task {
                for await proposal in responses {
                    return await input.execute(proposal, target: target, generation: generation)
                }
                return SkyDipResult(.unknown, "Missing reply")
            }
            try await Task.sleep(nanoseconds: 2_000_000)
            let before = fixture.applied
            let stopStart = DispatchTime.now().uptimeNanoseconds
            guard SkyDipCommand.parse("Stop.") == .stop else { throw Failure("Missing stop command.") }
            input.cancel()
            let invalid = input.generation != generation
            let stopElapsed = elapsed(stopStart)
            responder.yield(.nextTab)
            responder.finish()
            let result = await delayed.value
            if trial >= 0 && invalid && result.status == .cancelled && fixture.applied == before {
                rejected += 1
                stop.append(stopElapsed)
            }
        }
        let errors = trials * 3 - tab.count - scroll.count - stop.count
        let report = Report(
            next_tab_committed_text_to_verified_bitmap: Samples(tab, attempts: trials),
            scroll_twice_committed_text_to_verified_bitmap: Samples(scroll, attempts: trials),
            stop_text_to_local_generation_invalidated: Samples(stop, attempts: trials),
            late_proposals_rejected: rejected, errors: errors
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        print(String(decoding: try encoder.encode(report), as: UTF8.self))
        if errors > 0 { throw Failure("Fixture verification failed. See the JSON report.") }
    }

    /// Draw three independently identifiable, page-sized bands.
    private final class Bands: NSView {
        var colors: [NSColor] = []
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            for (i, color) in colors.enumerated() {
                let band = NSRect(x: 0, y: CGFloat(i) * 160, width: bounds.width, height: 160)
                color.setFill()
                NSBezierPath(rect: band).fill()
            }
        }
    }

    @MainActor
    private final class Fixture {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 160))
        let tabs = NSTabView(frame: NSRect(x: 0, y: 0, width: 200, height: 160))
        let scroll = NSScrollView(frame: NSRect(x: 200, y: 0, width: 200, height: 160))
        let window: NSWindow
        var applied = 0

        init() {
            window = NSWindow(contentRect: root.frame, styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = root
            root.addSubview(tabs)
            root.addSubview(scroll)
            tabs.tabViewType = .noTabsNoBorder
            for color in [NSColor.red, NSColor.blue] {
                let page = Bands(frame: tabs.bounds)
                page.colors = [color]
                let item = NSTabViewItem(identifier: nil)
                item.view = page
                tabs.addTabViewItem(item)
            }
            let document = Bands(frame: NSRect(x: 0, y: 0, width: 200, height: 640))
            document.colors = [.red, .green, .blue, .green]
            scroll.borderType = .noBorder
            scroll.hasVerticalScroller = false
            scroll.hasHorizontalScroller = false
            scroll.documentView = document
            root.layoutSubtreeIfNeeded()
        }

        func reset() {
            tabs.selectTabViewItem(at: 0)
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
            applied = 0
        }

        func apply(_ command: SkyDipCommand) -> SkyDipResult {
            applied += 1
            switch command {
            case .nextTab:
                tabs.selectNextTabViewItem(nil)
                guard tabs.selectedTabViewItem === tabs.tabViewItem(at: 1) else { return SkyDipResult(.unknown, "Tab") }
            case .scroll(1):
                let y = scroll.contentView.bounds.minY + 160
                scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
                scroll.reflectScrolledClipView(scroll.contentView)
                guard abs(scroll.contentView.bounds.minY - y) < 0.5 else { return SkyDipResult(.unknown, "Scroll") }
            default: return SkyDipResult(.denied, "Unsupported fixture action")
            }
            return SkyDipResult(.verified, "OK")
        }

        /// Verify the actual view state and pixels independently of the injected receipt.
        func matches(tab: Int, row: Int) -> Bool {
            root.layoutSubtreeIfNeeded()
            guard tabs.selectedTabViewItem === tabs.tabViewItem(at: tab),
                  abs(scroll.contentView.bounds.minY - CGFloat(row) * 160) < 0.5,
                  let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return false }
            root.cacheDisplay(in: root.bounds, to: bitmap)
            func matchesColor(_ x: Int, blue: Bool) -> Bool {
                guard let color = bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB) else {
                    return false
                }
                return blue ? color.blueComponent > 0.8 && color.redComponent < 0.2
                            : color.redComponent > 0.8 && color.blueComponent < 0.2
            }
            return matchesColor(bitmap.pixelsWide / 4, blue: tab == 1)
                && matchesColor(bitmap.pixelsWide * 3 / 4, blue: row == 2)
        }
    }
}
