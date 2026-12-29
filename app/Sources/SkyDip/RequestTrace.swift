import Foundation
import MiniSkydiveKit

/// Ephemeral timestamps only. No command, window, screen, transcript or
/// service content can be supplied to this type. The application does not
/// persist traces. Diagnostic runs export a separate, allowlisted subset.
struct RequestTrace: Sendable {
    enum Phase: String, Sendable {
        case onset, partial, release, commit, routed, accessibility, vision, model, decision
        case review, approved, queued, dispatch, nativeResult, receipt, feedback
    }
    enum Outcome: String, Sendable { case finished, rejected, stopped, uncertain, error, paused }
    struct Step: Sendable {
        let id: UUID
        let requested: ContinuousClock.Instant
        var dispatched: ContinuousClock.Instant?
        var posts = 0
        var returned: ContinuousClock.Instant?
        var result: SkyDipResult.Status?
    }

    let id: UUID
    private(set) var phases: [Phase: ContinuousClock.Instant] = [:]
    private(set) var steps = [Step]()
    private(set) var models = 0
    private(set) var reviews = 0
    private(set) var outcome: Outcome?

    init(id: UUID = UUID()) { self.id = id }

    mutating func record(_ phase: Phase, at time: ContinuousClock.Instant = .now) {
        guard outcome == nil else { return }
        if phase == .model { models += 1 }
        if phase == .review { reviews += 1 }
        if phases[phase] == nil { phases[phase] = time }
    }

    mutating func enqueue(_ step: UUID) {
        guard outcome == nil, steps.count < 128 else { return }
        record(.queued)
        steps.append(Step(id: step, requested: .now))
    }

    mutating func dispatched(_ step: UUID, at time: ContinuousClock.Instant) {
        guard outcome == nil, let index = steps.lastIndex(where: { $0.id == step }),
              steps[index].returned == nil else { return }
        if steps[index].dispatched == nil { steps[index].dispatched = time }
        steps[index].posts += 1
        record(.dispatch, at: time)
    }

    mutating func returned(_ step: UUID, _ result: SkyDipResult.Status) {
        guard outcome == nil, let index = steps.lastIndex(where: { $0.id == step }),
              steps[index].returned == nil else { return }
        steps[index].returned = .now
        steps[index].result = result
        record(.nativeResult)
    }

    mutating func finish(_ value: Outcome) {
        guard outcome == nil else { return }
        record(.receipt)
        outcome = value
    }

    static func milliseconds(_ start: ContinuousClock.Instant, _ end: ContinuousClock.Instant) -> Double {
        let span = start.duration(to: end).components
        return Double(span.seconds) * 1_000 + Double(span.attoseconds) / 1e15
    }
}

extension Desk {
    func finishTrace(_ id: UUID, as result: RequestTrace.Outcome) {
        guard var trace = measuring, trace.id == id else { return }
        trace.finish(result)
        measuring = nil
        mostRecentReceipt = trace
        onReceipt?(trace)
    }

    /// Keep the same step identifier in the trace and native deduplication
    /// cache. A response after takeover cannot advance a different request.
    func dispatchEffect(_ command: SkyDipCommand, target: SkyDipTarget?, generation: UInt64) async -> SkyDipResult {
        let request = measuring?.id
        let step = UUID()
        measuring?.enqueue(step)
        let scope = interaction
        let deadline = activeProgress?.deadline ?? .infinity
        let result = await input.execute(command, target: target, generation: generation, id: step,
                                         deadline: deadline) { [weak self] event in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.interaction == scope, self.input.generation == generation,
                      self.measuring?.id == request, !self.paused else { return }
                self.measuring?.dispatched(step, at: event.instant)
                if self.showsCursor, let point = event.point { self.showCursor(point, event.kind) }
            }
        }
        if measuring?.id == request { measuring?.returned(step, result.status) }
        return result
    }
}
