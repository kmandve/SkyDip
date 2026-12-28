import CoreGraphics
import Foundation
import Testing
@testable import MiniSkydiveKit

@Suite("SkyDip committed input")
struct SkyDipInputTests {
    private let browser = SkyDipTarget(pid: 71, bundleID: "com.apple.Safari", windowTitle: "Example",
                                      bounds: CGRect(x: -1340, y: 22, width: 1000, height: 650))

    @Test("Whole command variants and bounded counts")
    func grammar() {
        let cases: [(String, SkyDipCommand)] = [
            ("Next tab.", .nextTab), ("Switch tab", .nextTab), ("switch tabs", .nextTab),
            ("switch a tab", .nextTab), ("switch the tab", .nextTab), ("change tabs", .nextTab),
            ("next browser tab", .nextTab), ("switch to the next browser tab", .nextTab),
            ("tab right", .nextTab), ("previous browser tab", .previousTab), ("tab left", .previousTab),
            ("Please switch to the next tab!", .nextTab), ("go to previous tab", .previousTab),
            ("open a new browser tab and focus search", .newTab), ("clear the marks", .clearMarks),
            ("open Chrome… actually Safari.", .openApp("com.apple.Safari")),
            ("Open Google Chrome, actually open Safari", .openApp("com.apple.Safari")),
            ("switch to Safari", .openApp("com.apple.Safari")),
            ("Scroll down twice.", .scroll(2)), ("scroll up 3 times", .scroll(-3)),
            ("find Blue Team", .find("Blue Team")), ("find", .find("")),
            ("write the words open Chrome", .draft("open Chrome")),
            ("Open Calculator and calculate 29 times 41.", .calculate(29, 41)),
            ("Calculate 29×41", .calculate(29, 41)), ("pause listening", .pause), ("stop", .stop)
        ]
        for (phrase, expected) in cases {
            #expect(SkyDipCommand.parse(phrase) == expected)
        }
        #expect(SkyDipCommand.parse("compare the selected sheets") == nil)
        #expect(SkyDipCommand.parse("What is on this screen?") == nil)
        #expect(SkyDipCommand.parse("type switch a tab") == .draft("switch a tab"))
        #expect(SkyDipCommand.parse("switch a tab and send this") == nil)
    }

    @Test("Negations, quotations and ambiguous launches cannot open applications")
    func noFalseOpen() {
        for phrase in ["Don't open Chrome", "DON’T open Chrome.", "Do not open Chrome",
                       "Don't switch a tab", "“tab left”", "Can you switch the tab?", "Do not change tabs",
                       "How do I open Chrome?", "“Open Chrome”", "open Chrome actually",
                       "Open Chrome actually Safari and buy a ticket", "launch Terminal",
                       "run rm", "Open Chrome; open Safari", "scroll down 99 times", ""] {
            guard case .blocked = SkyDipCommand.parse(phrase) else {
                Issue.record("Unsafe fallback for \(phrase)")
                continue
            }
        }
        #expect(SkyDipCommand.parse("type next tab") == .draft("next tab"))
    }

    @Test("Duplicate requests produce one verified effect, repeated scrolls retain their count")
    func duplicateAndCount() async {
        let target = browser
        var actions = [SkyDipCommand]()
        let gate = SkyDipInput(observe: { target }) { command, actual, _ in
            #expect(target == actual)
            actions.append(command)
            return SkyDipResult(.verified, "ok")
        }
        let id = UUID()
        async let first = gate.execute(.scroll(2), target: target, generation: 0, id: id)
        async let duplicate = gate.execute(.scroll(2), target: target, generation: 0, id: id)
        let (a, b) = await (first, duplicate)
        #expect(a == b)
        #expect(a.verified)
        #expect(actions == [.scroll(1), .scroll(1)])
        let next = await gate.execute(.nextTab, target: target, generation: 0)
        #expect(next.verified)
        #expect(actions.count == 3)
    }

    @Test("A stale epoch, bad target and unsupported app all deny before dispatch")
    func failClosed() async {
        let target = browser
        let terminal = SkyDipTarget(pid: 99, bundleID: "com.apple.Terminal",
                                    windowTitle: target.windowTitle, bounds: target.bounds)
        var active = target
        let gate = SkyDipInput(observe: { active }) { _, _, _ in
            Issue.record("An invalid command reached the native executor.")
            return .unconfirmed
        }
        let revision = gate.generation
        gate.cancel()
        let stale = await gate.execute(.nextTab, target: target, generation: revision)
        #expect(stale.status == .cancelled)
        for command in [SkyDipCommand.scroll(Int.min), .scroll(0), .scroll(6),
                        .calculate(Int.max, 1), .openApp("com.apple.Terminal"),
                        .draft("text"), .draft("text\nreturn"), .click(CGPoint(x: -800, y: 300), "Send now"),
                        .click(CGPoint(x: -800, y: 300), ""), .click(CGPoint(x: 400, y: 300), "Blue"),
                        .pause, .clearMarks, .blocked("No")] {
            let result = await gate.execute(command, target: target, generation: gate.generation)
            #expect(result.status == .denied)
        }
        active = terminal
        for command in [SkyDipCommand.draft("x"), .nextTab, .scroll(-1)] {
            let result = await gate.execute(command, target: terminal, generation: gate.generation)
            #expect(result.status == .denied)
        }
        let switched = await gate.execute(.nextTab, target: target, generation: gate.generation)
        #expect(switched.status == .denied)
    }

    @Test("A denied or unknown first effect never authorizes a second scroll")
    func unknownStops() async {
        let target = browser
        for outcome in [SkyDipResult.Status.unknown, .denied] {
            var count = 0
            let gate = SkyDipInput(observe: { target }) { _, _, _ in
                count += 1
                return SkyDipResult(outcome, "not confirmed")
            }
            let result = await gate.execute(.scroll(-2), target: target, generation: 0)
            #expect(result.status == outcome)
            #expect(count == 1)
        }
    }

    @Test("Cancellation during a verified pair discards remaining input")
    func interrupt() async {
        let target = browser
        var count = 0
        weak var owner: SkyDipInput?
        let gate = SkyDipInput(observe: { target }) { _, _, active in
            count += 1
            #expect(active())
            owner?.cancel()
            #expect(!active())
            return SkyDipResult(.verified, "first scroll")
        }
        owner = gate
        let result = await gate.execute(.scroll(2), target: target, generation: 0)
        #expect(result.status == .cancelled)
        #expect(count == 1)
    }

    @Test("A focused window change between actions stops the pair")
    func moved() async {
        let target = browser
        var observed = target
        var count = 0
        let gate = SkyDipInput(observe: { observed }) { _, _, _ in
            count += 1
            observed = SkyDipTarget(pid: target.pid, bundleID: target.bundleID, windowTitle: target.windowTitle,
                                    bounds: target.bounds.offsetBy(dx: 100, dy: 0))
            return SkyDipResult(.verified, "first scroll")
        }
        let result = await gate.execute(.scroll(2), target: target, generation: 0)
        #expect(result.status == .unknown)
        #expect(count == 1)
    }
}
