import Foundation
import Testing
@testable import MiniSkydiveKit

struct SkyDipTaskTests {
    let target = SkyDipTarget(pid: 105, bundleID: "com.apple.Safari", windowTitle: "Test",
                              bounds: CGRect(x: -600, y: 200, width: 600, height: 500))

    @Test func parseAllBeforeActing() throws {
        #expect(try SkyDipStep.steps("Fill City with Denver then click Filter then wait for Results") ==
            [.fill("City", "Denver"), .press("Filter"), .see("Results")])
        #expect(try SkyDipStep.steps("task switch a tab") == [.key(.nextTab)])
        #expect(try SkyDipStep.steps("Task next tab then scroll down twice") == [.key(.nextTab), .key(.scroll(2))])
        #expect(try SkyDipStep.steps("Click here.") == [.atPointer])
        #expect(try SkyDipStep.steps("click at 87, 43") == [.at(87,43)])
        #expect(try SkyDipStep.steps("Enter A B into Topic") == [.fill("Topic","A B")])
        #expect(try SkyDipStep.steps("Task: sort the current page") == [.goal("sort the current page")])
        #expect(try SkyDipStep.steps("Type click here then click Filter") == nil)
        #expect(try SkyDipStep.steps("Don't click here") == nil)
        #expect(try SkyDipStep.steps("press Next?") == nil)
        for bad in ["click at -2 120", "click at 1", "Click Next then Delete all", "Fill name with",
                    "click First then click Delete", "click here then click there",
                    Array(repeating: "next tab", count: 13).joined(separator:" then ")] {
            #expect(throws: SkyDipBlock.self) { try SkyDipStep.steps(bad) }
        }
    }

    @Test func uncertainEffectsCannotRestart() throws {
        var state = SkyDipProgress(start: target, steps: [.press("View"),.see("Result")])
        try state.begin("first")
        #expect(state.uncertain)
        #expect(throws: SkyDipBlock.stalled) { try state.verify(SkyDipResult(.unknown, "lost")) }
        #expect(throws: SkyDipBlock.limit) { try state.begin("second") }
        #expect(throws: SkyDipBlock.limit) { try state.decision() }
        #expect(throws: SkyDipBlock.stalled) { try state.observed("false success") }
        try state.verify(SkyDipResult(.verified, "Result appeared"))
        #expect(state.current == .see("Result"))
        try state.observed("done")
        #expect(state.current == nil)
    }

    @Test func taskLimitsAndCorrections() throws {
        var state = SkyDipProgress(start: target, steps: [.goal("Review items")])
        try state.begin("a")
        try state.verify(SkyDipResult(.verified, "Opened first item"), advance: false)
        try state.revise("Only show June")
        #expect(state.history.count == 1 && state.adjustments == ["Only show June"])
        #expect(throws: SkyDipBlock.stalled) { try state.begin("a") }
        for _ in 0..<16 { try state.decision() }
        #expect(throws: SkyDipBlock.limit) { try state.decision() }
    }

    @Test func proposalShape() throws {
        #expect(try SkyDipChoice.decode(#"{"action":"point","text":"Palette","x":75,"y":242}"#).x == 75)
        #expect(try SkyDipChoice.decode(#"{"action":"fill","id":4,"text":"Denver"}"#).id == 4)
        for bad in [
            #"{"action":"point","x":1000,"y":1,"text":"Open"}"#,
            #"{"action":"point","x":-1,"y":1,"text":"Open"}"#,
            #"{"action":"point","x":50,"y":50,"text":"Buy"}"#,
            #"{"action":"fill","id":1,"text":"bad\nreturn"}"#,
            #"{"action":"fill","id":1,"text":"One","text":"Two"}"#,
            #"{"action":"fill","id":1,"text":"One","send":true}"#
        ] { #expect(throws: SkyDipBlock.invalid) { try SkyDipChoice.decode(bad) } }
    }

    @Test func expiringConversation() {
        var turns = SkyDipConversation()
        for n in 1...12 { turns.add("Q\(n)", "A\(n)", now: Double(n)) }
        #expect(turns.context(now: 15).map { $0["answer"] } == ["A10","A11","A12"])
        #expect(turns.context(now: 200).isEmpty)
        #expect(turns.context(now: 1).isEmpty)
    }

    @Test func goalBindsNamesAndKeepsOriginalIDsAcrossSteps() throws {
        let goal = "Fill Web topic with Oslo, then press Review 3."
        let items = [
            SkyDipCandidate(label: "Project name", role: "AXTextField", bounds: target.bounds),
            SkyDipCandidate(label: "Preview 3", role: "AXButton", bounds: target.bounds),
            SkyDipCandidate(label: "Web topic", role: "AXTextField", bounds: target.bounds),
            SkyDipCandidate(label: "Review 3", role: "AXButton", bounds: target.bounds)
        ]
        var job = SkyDipProgress(start: target, steps: [.goal(goal)])
        #expect(job.proposals(for: goal, candidates: items) == [3: .fill, 4: .choose])
        try job.begin("field")
        try job.verify(SkyDipResult(.verified, "Field verified"), advance: false, control: items[2])
        #expect(job.proposals(for: goal, candidates: items) == [4: .choose])
        try job.begin("button")
        try job.verify(SkyDipResult(.verified, "Pressed"), advance: false, control: items[3])
        // The original button disappeared. Its near match is not a substitute.
        #expect(job.proposals(for: goal, candidates: Array(items.prefix(2))).isEmpty)
        try job.revise("Use Preview 3 instead")
        #expect(job.proposals(for: goal, candidates: items) == [2: .choose])
    }

    @Test func unnamedGoalsStillOfferEligibleControls() {
        let goal = "Show the available options"
        let job = SkyDipProgress(start: target, steps: [.goal(goal)])
        let items = [
            SkyDipCandidate(label: "Send", role: "AXButton", bounds: target.bounds),
            SkyDipCandidate(label: "Preview", role: "AXButton", bounds: target.bounds),
            SkyDipCandidate(label: "Category", role: "AXComboBox", bounds: target.bounds),
            SkyDipCandidate(label: "Unknown", role: "AXGroup", bounds: target.bounds)
        ]
        #expect(job.proposals(for: goal, candidates: items) == [2: .choose, 3: .fill])
    }
}
