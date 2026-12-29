import AppKit
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

@MainActor
struct SkyDipRecoveryTests {
    private let a = SkyDipTarget(pid: 90, bundleID: "com.apple.Safari", windowTitle: "Search",
                                 bounds: CGRect(x: 0, y: 0, width: 500, height: 340))
    private let b = SkyDipTarget(pid: 91, bundleID: "com.apple.Notes", windowTitle: "Notes",
                                 bounds: CGRect(x: 0, y: 0, width: 500, height: 340))

    @Test func explicitGrammar() throws {
        #expect(try SkyDipStep.steps("Task switch to Safari then next tab then switch to Notes then press Browse") ==
            [.switchTo(a.bundleID), .key(.nextTab), .switchTo(b.bundleID), .press("Browse")])
        #expect(try SkyDipStep.steps("task fill City with Madrid then press Filter then wait up to 60 seconds for Madrid") ==
            [.fill("City", "Madrid"), .press("Filter"), .waitUntil("Madrid", seconds: 60)])
        #expect(try SkyDipStep.steps("task next tab and then wait until Home") == [.key(.nextTab), .see("Home")])
        #expect(throws: SkyDipBlock.unauthorized) { try SkyDipStep.steps("Task click Hereford then press Send") }
        #expect(try SkyDipStep.steps("replace City with São Paulo") == [.replace("City", "São Paulo")])
        #expect(try SkyDipStep.steps("Copy field Project name to Topic in Notes") ==
            [.copyField(source: "Project name", destination: "Topic", app: b.bundleID)])
        #expect(try SkyDipStep.steps("Copy field Project to Topic") ==
            [.copyField(source: "Project", destination: "Topic", app: nil)])
        #expect(try SkyDipStep.steps("switch to Safari then task compare the plans") ==
            [.switchTo(a.bundleID), .goal("compare the plans")])
        for bad in ["wait up to 99 seconds for Content", "replace password with key",
                    "copy field User to Topic in Imaginary", "copy field Name to Token",
                    "switch to Notes then switch to Unknown", "replace City with Bogotá then press Send"] {
            #expect(throws: SkyDipBlock.self) { try SkyDipStep.steps(bad) }
        }
    }

    @Test func correctedStepRetainsVerifiedPrefix() throws {
        var job = SkyDipProgress(start: a, steps: [.see("Ready"), .press("Wrong"), .see("Done")])
        try job.observed("Ready")
        try job.revise("actually click Filter")
        #expect(job.steps == [.see("Ready"), .press("Filter"), .see("Done")])
        #expect(job.history == ["Ready"])
        #expect(throws: SkyDipBlock.self) { try job.revise("click Send") }
        #expect(job.current == .press("Filter"))
        try job.revise("press Browse then wait for Report")
        #expect(job.steps == [.see("Ready"), .press("Browse"), .see("Report")])
        #expect(job.index == 1)
    }

    @Test func exactResultCanContinueAcrossAppsAndIsReviewedEvenInDirectMode() async throws {
        var front = a
        let start = a, destination = b
        var calls = [SkyDipCommand]()
        let input = SkyDipInput(observe: { front }) { command, _, _ in
            calls.append(command)
            if case .openApp = command { front = destination }
            return .init(.verified, "Changed")
        }
        let desk = Desk(input: input)
        desk.drive = true
        desk.direct = true
        desk.testSurface = { SkyDipView(target: $0, candidates: [], pointer: .zero, visibleText: ["Desk number 46"]) }
        defer { desk.privacyPause() }
        let steps: [SkyDipStep] = [.key(.nextTab), .goal("Reply only with the desk number"),
                                   .switchTo(destination.bundleID), .insertResult]
        let run = Task { try await desk.runSteps(.init(start: start, steps: steps), scope: desk.interaction,
                                                generation: input.generation, pid: start.pid) }
        defer { run.cancel() }
        for _ in 0..<100 where desk.review == nil { try await Task.sleep(for: .milliseconds(10)) }
        let review = try #require(desk.review)
        #expect(review.details.contains("46") && review.details.contains(destination.bundleID))
        #expect(calls == [.nextTab, .openApp(destination.bundleID)])
        desk.resolve(true)
        _ = try await run.value
        #expect(calls == [.nextTab, .openApp(destination.bundleID), .draft("46")])
    }

    @Test func changingAppsRequiresAnExplicitHandoff() throws {
        var job = SkyDipProgress(start: a, steps: [.switchTo(b.bundleID), .see("Done")])
        #expect(throws: SkyDipBlock.changed) { try job.arrived(b, bundle: b.bundleID) }
        try job.begin("switch")
        #expect(throws: SkyDipBlock.changed) { try job.arrived(a, bundle: b.bundleID) }
        #expect(throws: SkyDipBlock.unauthorized) { try job.arrived(a, bundle: a.bundleID) }
        try job.arrived(b, bundle: b.bundleID)
        try job.verify(.init(.verified, "Notes"))
        #expect(job.start == b)
        #expect(job.current == .see("Done"))
    }

    @Test func crossAppBoundaryAndRepeatedActions() async throws {
        var front = a
        let start = a, destination = b
        var actions = [SkyDipCommand]()
        let input = SkyDipInput(observe: { front }) { command, _, _ in
            actions.append(command)
            if case .openApp(let bundle) = command {
                front = bundle == destination.bundleID ? destination : start
            }
            return .init(.verified, "Checked")
        }
        let desk = Desk(input: input)
        desk.drive = true
        desk.direct = true
        desk.testSurface = { SkyDipView(target: $0, candidates: [], pointer: .zero, visibleText: [$0.windowTitle]) }
        defer { desk.privacyPause() }
        let request = "switch to Notes then wait for Notes then switch to Safari then " +
            Array(repeating: "next tab", count: 25).joined(separator: " then ")
        let steps = try #require(try SkyDipStep.steps(request))
        _ = try await desk.runSteps(.init(start: a, steps: steps), scope: desk.interaction,
                                    generation: input.generation, pid: a.pid)
        #expect(desk.stepsDone.count == 28)
        #expect(actions.filter { $0 == .nextTab }.count == 25)
        #expect(front == a)
        do {
            _ = try await desk.runSteps(.init(start: start, steps: [.switchTo("com.apple.Terminal")]),
                                        scope: desk.interaction, generation: input.generation, pid: start.pid)
            Issue.record("Excluded app handoff")
        } catch SkyDipBlock.changed { }
        #expect(actions.count == 27)
    }

    @Test func uncertainReceiptResumesObservationOnly() async throws {
        let target = a
        var calls = 0
        let input = SkyDipInput(observe: { target }) { _, _, _ in
            calls += 1
            return .init(.unknown, "Unknown")
        }
        let desk = Desk(input: input)
        desk.drive = true
        desk.direct = true
        desk.testSurface = { SkyDipView(target: $0, candidates: [], pointer: .zero, visibleText: ["Receipt"]) }
        defer { desk.privacyPause() }
        var job = SkyDipProgress(start: target, steps: [.press("Filter"), .see("Receipt")])
        try job.begin("Filter", proof: "Receipt")
        #expect(job.resumable)
        #expect(throws: SkyDipBlock.limit) { try job.revise("press Again") }
        _ = try await desk.runSteps(job, scope: desk.interaction, generation: input.generation, pid: target.pid)
        #expect(calls == 0 && desk.stepsDone.count == 2)
    }

    @Test func aNewlyExposedFieldCanProveNavigationWithoutReplayingTheClick() async throws {
        let target = a
        let edit = SkyDipCandidate(label: "Edit details", role: "AXButton", bounds: target.bounds)
        let field = SkyDipCandidate(label: "City", role: "AXTextField", bounds: target.bounds)
        var calls = [SkyDipCommand]()
        let input = SkyDipInput(observe: { target }) { action, _, _ in
            calls.append(action)
            return calls.count == 1 ? .init(.unknown, "No local button change") : .init(.verified, "Inserted")
        }
        let desk = Desk(input: input)
        desk.drive = true
        desk.direct = true
        desk.testSurface = { SkyDipView(target: $0, candidates: calls.isEmpty ? [edit] : [field], pointer: .zero) }
        defer { desk.privacyPause() }
        let steps = try #require(try SkyDipIntent.plan("Click Edit details then fill City with Austin"))
        _ = try await desk.runSteps(.init(start: target, steps: steps), scope: desk.interaction,
                                    generation: input.generation, pid: target.pid)
        #expect(calls == [.press(edit), .fill(field, "Austin")])
        #expect(desk.stepsDone.count == 2 && !desk.canContinue)
    }

    @Test func aTransitionRequiresNewUnambiguousEvidenceOfTheRightKind() throws {
        let city = SkyDipCandidate(label: "City", role: "AXTextField", bounds: a.bounds)
        let other = SkyDipCandidate(label: "City", role: "AXButton", bounds: a.bounds)
        func page(_ controls: [SkyDipCandidate], complete: Bool = true, lines: [String] = []) -> SkyDipView {
            SkyDipView(target: a, candidates: controls, pointer: .zero, visibleText: lines, complete: complete)
        }
        let start = page([])
        let proof = StepEvidence.control("City", field: true)
        #expect(proof.isAbsent(in: start))
        #expect(!proof.isAbsent(in: page([city])))
        #expect(!proof.isAbsent(in: page([], complete: false)))
        #expect(!proof.isSatisfied(by: page([], lines: ["City"])))
        #expect(!proof.isSatisfied(by: page([other])))
        #expect(!proof.isSatisfied(by: page([city, city])))
        #expect(!proof.isSatisfied(by: page([city], complete: false)))
        #expect(proof.isSatisfied(by: page([city])))
        let goal = "Open the timetable. Reply with only the platform number."
        let result = try #require(StepEvidence.result(for: goal))
        #expect(!result.isSatisfied(by: page([], lines: ["Platform number"])))
        #expect(!result.isSatisfied(by: page([], lines: ["Platform number 4", "Platform number 11"])))
        #expect(result.isSatisfied(by: page([], lines: ["Platform number 11"])))
        #expect(!result.isAbsent(in: page([], lines: ["Platform number 4"])))
        #expect(StepEvidence.result(for: "Find the entrance and tell me more") == nil)
    }

    @Test func backgroundConversationCannotTakeOverAnActiveTask() throws {
        let target = a
        let desk = Desk(input: SkyDipInput(observe: { target }) { _, _, _ in .stopped })
        desk.connect()
        defer { desk.privacyPause() }
        var job = SkyDipProgress(start: target, steps: [.see("Ready"), .press("Filter")])
        try job.observed("Ready")
        desk.activeProgress = job
        desk.working = true
        desk.caption = "Check the form"
        desk.listening = true // Send synthetic callbacks only. Never start audio.
        desk.voice.onActivity?()
        desk.voice.onEmptyUtterance?()
        #expect(desk.working && desk.activeProgress?.index == 1)
        desk.voice.onActivity?()
        desk.voice.onText?("unrelated conversation", false)
        desk.voice.onText?("unrelated conversation", true)
        #expect(desk.working && desk.activeProgress?.index == 1)
        #expect(desk.caption == "Check the form")
        desk.voice.onActivity?()
        desk.voice.onText?("actually", false)
        #expect(desk.working)
        desk.voice.onText?("actually I was talking to someone", true)
        #expect(desk.working)
        desk.voice.onActivity?()
        desk.voice.onText?("wait", false)
        #expect(!desk.working && desk.canContinue && desk.checkpoint?.history == ["Ready"])
        desk.voice.onText?("wait a second", true)
        #expect(!desk.working && desk.canContinue)
        desk.run("continue task click Send")
        #expect(desk.canContinue && desk.checkpoint?.current == .press("Filter"))
        desk.privacyPause()
        #expect(!desk.canContinue && desk.activeProgress == nil && desk.checkpoint == nil)
    }

    @Test func correctionsAndImmediateStopsHaveDifferentConsequences() throws {
        for text in ["Stop", "please stop!", "SkyDip, stop now.", "Cancel that", "cancel task"] {
            #expect(VoiceInterruption.detect(text, final: false) == .stop)
        }
        #expect(VoiceInterruption.detect("Pause", final: false) == .privacy)
        #expect(VoiceInterruption.detect("pause task", final: true) == .hold)
        #expect(VoiceInterruption.detect("Wait, click Reports", final: true) == .correction)
        #expect(VoiceInterruption.detect("no wait use the other one", final: false) == .correction)
        #expect(VoiceInterruption.detect("continue task", final: true) == .resume)
        #expect(VoiceInterruption.detect("open Chrome", final: false) == .background)
        #expect(VoiceInterruption.detect("open Chrome", final: true) == .hold)
        for text in ["climate change", "only yesterday", "don't open Chrome", "I said cancel", "yes",
                     "we should stop now", "actually we're done for today"] {
            #expect(VoiceInterruption.detect(text, final: true) == .background)
        }
        for text in ["Wait, click Reports", "Actually, click on Reports", "no wait, select Reports",
                     "instead click Reports", "I meant click Reports"] {
            var job = SkyDipProgress(start: a, steps: [.press("Wrong"), .see("Done")])
            try job.revise(text)
            #expect(job.current == .press("Reports"))
        }
    }

    @Test func boundedPaginationNeedsFreshEvidence() throws {
        let next = SkyDipCandidate(label: "Next page", role: "AXButton", bounds: a.bounds)
        var job = SkyDipProgress(start: a, steps: [.goal("Check each page")])
        try job.begin("press Next page 1")
        try job.verify(.init(.verified, "Advanced"), advance: false, control: next)
        #expect(job.proposals(for: "Check each page", candidates: [next])[1] == .choose)
        #expect(job.proposals(for: "Open Next page", candidates: [next]).isEmpty)
        #expect(throws: SkyDipBlock.stalled) { try job.begin("press Next page 1") }
        try job.begin("press Next page 2")
    }

    @Test func refusalCannotBecomeProof() throws {
        var job = SkyDipProgress(start: a, steps: [.press("Test"), .see("Done")])
        try job.begin("Test", proof: "Done")
        job.invalidateProof()
        #expect(!job.resumable)
        #expect(job.history.isEmpty)
    }

    @Test func spatialReferencesStayOnAxis() throws {
        func item(_ label: String, _ x: Int, _ y: Int) -> SkyDipCandidate {
            .init(label: label, role: "AXButton", bounds: CGRect(x: x, y: y, width: 36, height: 24))
        }
        let buttons = [item("Left", 0, 40), item("Center", 55, 40), item("Right", 110, 40),
                       item("Below", 55, 80), item("Bottom", 55, 120)]
        let view = SkyDipView(target: a, candidates: buttons, pointer: CGPoint(x: 70, y: 50))
        #expect(try view.pointed(.left) == buttons[0])
        #expect(try view.pointed(.right) == buttons[2])
        #expect(try view.pointed(.below) == buttons[3])
        #expect(throws: SkyDipBlock.ambiguous) { try view.pointed(.above) }
    }
}
