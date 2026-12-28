import CoreGraphics
import Foundation
import Testing
@testable import MiniSkydiveKit

@Suite("SkyDip constrained decisions and evidence")
struct SkyDipPlanTests {
    private let window = SkyDipTarget(pid: 57, bundleID: "com.apple.Safari", windowTitle: "Rows",
                                      bounds: CGRect(x: -400, y: 20, width: 350, height: 300))

    private func row(_ name: String, _ y: CGFloat) -> SkyDipCandidate {
        SkyDipCandidate(label: name, role: "AXRow", bounds: CGRect(x: -360, y: y, width: 250, height: 24))
    }

    @Test("Only a complete bounded decision has authority")
    func schema() throws {
        let choice = try SkyDipChoice.decode(#"{"action":"choose","id":1}"#)
        #expect(choice.action == .choose)
        #expect(choice.id == 1)
        let answer = try SkyDipChoice.decode(#"{"action":"answer","text":"Six rows"}"#)
        #expect(answer.text == "Six rows")
        let quoted = try SkyDipChoice.decode(#"{"action":"answer","text":"Label: \"4:30\""}"#)
        #expect(quoted.text == "Label: \"4:30\"")
        for data in [
            #"{"action":"previous","action":"next"}"#, #"{"action":"choose","id":2,"\u0069d":3}"#,
            #"{"action":"choose","id":0}"#, #"{"action":"choose","id":81}"#,
            #"{"action":"choose","id":1,"x":15}"#, #"{"action":"choose","id":"1"}"#,
            #"{"action":"next","text":"send"}"#, #"{"action":"clarify","text":"  "}"#,
            #"{"action":"click","x":12,"y":15}"#, #"{"action":"shell"}"#,
            #"{"action":"choose","id":1"#, #"{"action":"next"}{"action":"previous"}"#,
            String(repeating: "a", count: 8200)
        ] {
            #expect(throws: SkyDipBlock.invalid) { try SkyDipChoice.decode(data) }
        }
    }

    @Test("Unique labels must survive movement but fail on ambiguity and off-window bounds")
    func identify() throws {
        let a = row("Résumé A", 45)
        let b = row("B", 75)
        let moved = row("resume   a", 110)
        let view = SkyDipView(target: window, candidates: [a, b], pointer: b.point)
        #expect(try view.pointed() == b)
        #expect(try view.pointed(above: true) == a)
        let after = SkyDipView(target: window, candidates: [b, moved], pointer: b.point)
        #expect(try after.unique(a) == moved)
        let duplicates = SkyDipView(target: window, candidates: [a, moved], pointer: a.point)
        #expect(throws: SkyDipBlock.ambiguous) { try duplicates.pointed() }
        let outside = row("Outside", 470)
        let clipped = SkyDipView(target: window, candidates: [outside], pointer: outside.point)
        #expect(throws: SkyDipBlock.ambiguous) { try clipped.unique(outside) }
    }

    @Test("Resolve that one at the word time and never substitute a later frame")
    func history() throws {
        var timeline = SkyDipTimeline()
        let a = row("A", 50)
        let b = row("B", 50)
        timeline.add(SkyDipView(target: window, candidates: [a], pointer: a.point, time: 1))
        timeline.add(SkyDipView(target: window, candidates: [b], pointer: a.point, time: 1.2))
        timeline.add(SkyDipView(target: window, candidates: [b], pointer: a.point, time: 1.1))
        #expect(try timeline.anchor(at: 1.15)?.pointed() == a)
        #expect(try timeline.anchor(at: 1.25)?.pointed() == b)
        #expect(timeline.anchor(at: 0.9) == nil)
        #expect(timeline.anchor(at: 1.9) == nil)
        let different = SkyDipTarget(pid: 91, bundleID: window.bundleID, windowTitle: "Rows", bounds: window.bounds)
        timeline.add(SkyDipView(target: different, candidates: [b], pointer: b.point, time: 2))
        #expect(timeline.anchor(at: 1.25) == nil)
    }

    @Test("Corrections keep verified progress and total decision limits")
    func correction() throws {
        var job = SkyDipJob("Check invoices")
        try job.reserve("step")
        #expect(throws: SkyDipBlock.stalled) { try job.reserve("step") }
        #expect(throws: SkyDipBlock.stalled) { try job.record(.init(.unknown, "Lost"), identity: "unknown") }
        try job.record(.init(.verified, "Observed"), identity: "paid")
        for _ in 0..<8 { try job.beginDecision() }
        try job.correct("June only")
        try job.reserve("step")
        #expect(job.instructions == ["Check invoices", "June only"])
        #expect(job.verified == ["paid"])
        for _ in 0..<4 { try job.beginDecision() }
        #expect(throws: SkyDipBlock.limit) { try job.beginDecision() }
    }

    @Test("Only bounded sequences of locally supported navigation can form a recipe")
    func recipes() {
        #expect(SkyDipJob.recipe("Next tab, then scroll down twice.") == [.nextTab, .scroll(2)])
        #expect(SkyDipJob.recipe("next tab") == nil)
        #expect(SkyDipJob.recipe("next tab then send this") == nil)
        #expect(SkyDipJob.recipe("open Safari then next tab") == nil)
        #expect(SkyDipJob.recipe("next tab then don't scroll down") == nil)
        let long = Array(repeating: "next tab", count: 6).joined(separator: " then ")
        #expect(SkyDipJob.recipe(long) == nil)
    }
}
