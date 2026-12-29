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
                    Array(repeating: "next tab", count: 49).joined(separator:" then ")] {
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

    @Test func correctingAndResumingCannotRefillTheTaskClock() throws {
        var state = SkyDipProgress(start: target, steps: [.goal("Read the best option")], started: 20)
        try state.decision()
        try state.revise("exclude shipping")
        let resumed = state
        #expect(resumed.deadline == 20 + SkyDipProgress.timeLimit && resumed.decisions == 1)
        #expect(resumed.allowsWork(at: resumed.deadline - 0.01))
        #expect(!resumed.allowsWork(at: resumed.deadline))
        #expect(!resumed.allowsWork(at: .nan))
        let input = SkyDipInput()
        var count = 0
        let permit = SkyDipPermit(owner: input, generation: input.generation, deadline: 0)
        #expect(!permit.active)
        let sent = permit.issue { count += 1 }
        #expect(!sent && count == 0)
    }

    @Test func mailAndLinkCommandsNeverBecomeGoals() throws {
        let combined = "open email from Mira Chen about Project briefing then click link View agenda"
        for request in [combined, "Please \(combined).", "Task: \(combined)", "Task \(combined)"] {
            #expect(try SkyDipStep.steps(request) == [
                .email(sender: "Mira Chen", subject: "Project briefing"), .link("View agenda")
            ])
        }
        #expect(try SkyDipStep.steps("Open email from Mira Chen") == [.email(sender: "Mira Chen", subject: nil)])
        #expect(try SkyDipStep.steps("Open email about Travel plans") == [.email(sender: nil, subject: "Travel plans")])
        #expect(try SkyDipStep.steps("Task OPEN link View agenda") == [.link("View agenda")])
        #expect(try SkyDipStep.steps("click   link View agenda") == [.link("View agenda")])
        for request in ["open email", "open email from", "open email from about Plan",
                        "open email about", "Task open email from Mira about", "open email Mira",
                        "click link", "Task open link", "open email from Sender then click link Send",
                        "open link Reply all", "click link Verify identity", "open link Security code"] {
            #expect(throws: SkyDipBlock.self) { try SkyDipStep.steps(request) }
        }
        #expect(SkyDipCommand.parse("type \(combined)") == .draft(combined))
        for request in ["Don't open link View agenda", "Open email from Mira?", "Open link https://example.invalid"] {
            guard case .blocked = SkyDipCommand.parse(request) else { Issue.record("Unsafe phrase"); continue }
        }
    }

    @Test func requireOneWholeMessageRecordAndCompleteObservation() throws {
        func item(_ label: String, role: String = "AXButton") -> SkyDipCandidate {
            .init(label: label, role: role, bounds: target.bounds, url: URL(string: "https://example.invalid/#mail"))
        }
        func page(_ items: [SkyDipCandidate]) -> SkyDipView {
            .init(target: target, candidates: items, pointer: .zero, visibleText: ["Mira Chen · Project briefing"])
        }
        let mira = item("Mira Chen · Travel plans")
        let alex = item("Alex Rivera • Project briefing")
        let wanted = SkyDipStep.email(sender: "Mira Chen", subject: "Project briefing")
        let sender = SkyDipStep.email(sender: "Mira Chen", subject: nil)
        let subject = SkyDipStep.email(sender: nil, subject: "Project briefing")
        let mismatches = [mira, alex, item("Amira Chen · Project briefing"), item("Mira Chen Project briefing"),
                          item("Mira Chen · Project briefing · Other"),
                          item("Mira Chen · Project briefing", role: "AXTextField")]
        #expect(try wanted.visibleMatch(in: page(mismatches)) == nil)
        #expect(try sender.visibleMatch(in: page([mira, alex])) == mira)
        #expect(try subject.visibleMatch(in: page([mira, alex])) == alex)
        for role in ["AXRow", "AXButton", "AXLink"] {
            let selected = item("MÍRA  Chen — Project Ｂriefing", role: role)
            let view = page(mismatches + [selected])
            #expect(try wanted.visibleMatch(in: view) == selected)
            #expect(throws: SkyDipBlock.ambiguous) { try sender.visibleMatch(in: view) }
            #expect(throws: SkyDipBlock.ambiguous) { try subject.visibleMatch(in: view) }
            #expect(throws: SkyDipBlock.ambiguous) {
                try wanted.visibleMatch(in: page([selected, item("Mira Chen · Project briefing")]))
            }
        }
        let truncated = page([mira] + Array(repeating: alex, count: 79) + [mira])
        #expect(throws: SkyDipBlock.ambiguous) { try sender.visibleMatch(in: truncated) }
    }

    @Test func explicitLinkBindsExactDestinationAndRole() throws {
        let step = SkyDipStep.link("View agenda")
        func link(_ suffix: String) -> SkyDipCandidate {
            .init(label: "View agenda", role: "AXLink", bounds: target.bounds,
                  url: URL(string: "https://example.invalid/" + suffix))
        }
        func page(_ items: [SkyDipCandidate]) -> SkyDipView {
            .init(target: target, candidates: items, pointer: .zero)
        }
        let button = SkyDipCandidate(label: "View agenda", role: "AXButton", bounds: target.bounds)
        let actual = link("day?ref=private-value#agenda")
        #expect(try step.visibleMatch(in: page([button])) == nil)
        #expect(try step.visibleMatch(in: page([button, actual])) == actual)
        #expect(actual.linkHost == "example.invalid")
        #expect(!String(describing: actual).contains("private-value"))
        for other in [link("day?ref=private-value#other"), link("day?ref=two#agenda"), link("week")] {
            #expect(throws: SkyDipBlock.ambiguous) { try step.visibleMatch(in: page([actual, other])) }
            #expect(throws: SkyDipBlock.changed) { try page([other]).unique(actual) }
        }
        for url in [nil, URL(string: "mailto:test@example.invalid"), URL(string: "https://example.invalid/reset")] {
            let unbound = SkyDipCandidate(label: actual.label, role: actual.role, bounds: target.bounds, url: url)
            #expect(throws: SkyDipBlock.unauthorized) { try step.visibleMatch(in: page([unbound])) }
            #expect(throws: SkyDipBlock.ambiguous) { try step.visibleMatch(in: page([unbound, actual])) }
        }
    }

    @Test func taskLimitsAndCorrections() throws {
        var state = SkyDipProgress(start: target, steps: [.goal("Review items")])
        try state.begin("a")
        try state.verify(SkyDipResult(.verified, "Opened first item"), advance: false)
        try state.revise("Only show June")
        #expect(state.history.count == 1 && state.adjustments == ["Only show June"])
        #expect(throws: SkyDipBlock.stalled) { try state.begin("a") }
        for _ in 0..<SkyDipProgress.maxDecisions { try state.decision() }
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
        #expect(turns.context(now: 15).map { $0["answer"] } == (5...12).map { "A\($0)" })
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

    @Test func laterStagesCanMatchANewNounButMayNotRepeatAnOldControl() throws {
        let goal = "Open the shipping details and check the tracking page for the parcel"
        func button(_ label: String) -> SkyDipCandidate {
            SkyDipCandidate(label: label, role: "AXButton", bounds: target.bounds)
        }
        let first = button("Shipping details"), next = button("View tracking")
        var job = SkyDipProgress(start: target, steps: [.goal(goal)])
        #expect(job.proposals(for: goal, candidates: [first, next]) == [1: .choose])
        try job.begin("shipping")
        try job.verify(.init(.verified, "Moved"), advance: false, control: first)
        #expect(job.proposals(for: goal, candidates: [button("New shipping details"), next]) == [2: .choose])
        for items in [[button("New shipping details")], [button("Tracking help"), next],
                      [button("Delete tracking")], [button("Check details")], [button("Tracking 123")],
                      [button("Open page")]] {
            #expect(job.proposals(for: goal, candidates: items).isEmpty)
        }
        #expect(job.proposals(for: "Check shipping details only", candidates: [next]).isEmpty)
        #expect(job.proposals(for: "Open shipping details without tracking", candidates: [next]).isEmpty)
    }
}
