import Foundation
import MiniSkydiveKit

/// Synthetic controller exercise. Even if an assertion fails, this desk has
/// neither a live target observer nor a system event dispatcher.
@MainActor
enum TaskChecks {
    private final class Fixture {
        var value = ""
        var presses = 0
        var scans = 0
        var delayed = false
        var finished = false
        var missing = false
        let field = SkyDipCandidate(label: "City", role: "AXTextField", bounds: CGRect(x: 22, y: 50, width: 180, height: 30))
        let button = SkyDipCandidate(label: "Filter", role: "AXButton", bounds: CGRect(x: 30, y: 110, width: 80, height: 26))

        func update(_ command: SkyDipCommand) -> SkyDipResult {
            switch command {
            case .fill(let item, let text) where item == field && value.isEmpty:
                value = text
                return SkyDipResult(.verified, "City filled")
            case .press(let item) where item == button:
                presses += 1
                if !delayed { finished = true }
                return SkyDipResult(delayed ? .unknown : .verified, "Filter pressed")
            default: return SkyDipResult(.denied, "Unexpected action")
            }
        }

        func sample(_ target: SkyDipTarget) -> SkyDipView {
            scans += 1
            if delayed && presses == 1 && scans >= 5 { finished = true }
            var candidates = [SkyDipCandidate]()
            if value.isEmpty { candidates.append(field) }
            if !value.isEmpty && !finished && !missing { candidates.append(button) }
            return SkyDipView(target: target, candidates: candidates, pointer: .zero,
                              visibleText: finished ? ["Denver results"] : [])
        }
    }

    static func run(model: Bool = false) async throws {
        let target = SkyDipTarget(pid: 99, bundleID: "com.apple.Safari", windowTitle: "Fixture",
                                  bounds: CGRect(x: 0, y: 0, width: 600, height: 400))
        let state = Fixture()
        let input = SkyDipInput(observe: { target }) { command, _, active in
            DispatchQueue.main.sync {
                guard active() else { return SkyDipResult(.cancelled, "Cancelled") }
                return state.update(command)
            }
        }
        let desk = Desk(input: input)
        desk.drive = true
        desk.direct = true
        desk.testSurface = { state.sample($0) }
        defer { desk.privacyPause() }
        if model {
            let start = ContinuousClock.now
            _ = try await desk.runSteps(SkyDipProgress(start: target, steps: [
                .goal("Fill City with Denver, then press Filter. When Denver results is visible answer with Denver.")
            ]), scope: desk.interaction, generation: input.generation, pid: target.pid)
            guard state.value == "Denver", state.presses == 1, state.finished, desk.stepsDone.count == 2,
                  !desk.canContinue, desk.answer.localizedCaseInsensitiveContains("Denver") else {
                throw SkyError("Model workflow failed verification.")
            }
            print("Local model workflow reached verified result in \(start.duration(to: .now)).")
            return
        }
        guard let steps = try SkyDipStep.steps("Fill City with Denver then click Filter then wait for Denver results")
        else { throw SkyDipBlock.invalid }
        state.delayed = true
        let start = ContinuousClock.now
        _ = try await desk.runSteps(SkyDipProgress(start: target, steps: steps),
                                    scope: desk.interaction, generation: input.generation, pid: target.pid)
        guard state.finished, state.value == "Denver", state.presses == 1, desk.stepsDone.count == 3
        else { throw SkyError("Delayed UI recovery failed.") }
        print("Verified delayed result without a duplicate press in \(start.duration(to: .now)).")
        state.finished = false
        state.scans = 0
        state.presses = 0
        do {
            _ = try await desk.runSteps(SkyDipProgress(start: target, steps: [.press("Filter")]),
                                        scope: desk.interaction, generation: input.generation, pid: target.pid)
            throw SkyDipBlock.invalid
        } catch let error as SkyError {
            guard error.message == "Filter pressed", !desk.canContinue, state.presses == 1 else { throw SkyDipBlock.invalid }
        }
        state.delayed = false
        state.presses = 0
        state.missing = true
        do {
            _ = try await desk.runSteps(SkyDipProgress(start: target, steps: [.press("Filter")]),
                                        scope: desk.interaction, generation: input.generation, pid: target.pid)
            throw SkyDipBlock.invalid
        } catch is SkyError { }
        guard let checkpoint = desk.checkpoint, desk.canContinue, state.presses == 0 else { throw SkyDipBlock.invalid }
        state.missing = false
        desk.clearProgress()
        _ = try await desk.runSteps(checkpoint, scope: desk.interaction, generation: input.generation, pid: target.pid)
        guard state.finished && state.presses == 1 else { throw SkyDipBlock.invalid }
        print("Verified resumable missing control and blocked ambiguous input replay.")

        let revision = input.generation
        desk.workbook.book = "Synthetic book"
        desk.workbook.output = Data([1, 2, 3])
        desk.answer = "Synthetic answer"
        desk.rememberTurn("Synthetic question")
        desk.privacyPause()
        desk.run("Press Filter")
        guard desk.paused, !desk.working, !desk.drive, !desk.direct, !desk.canContinue,
              desk.stepsDone.isEmpty, desk.checkpoint == nil, input.generation != revision,
              desk.workbook.book == nil, desk.workbook.output == nil, desk.answer.isEmpty,
              desk.conversation.context(now: desk.uptime).isEmpty, state.presses == 1 else {
            throw SkyError("Privacy pause failed to clear task state.")
        }
        print("Verified pause clears workbook, history and control and blocks further input.")
    }
}
