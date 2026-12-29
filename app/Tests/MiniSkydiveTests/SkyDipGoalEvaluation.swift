import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

/// SKYDIP_GOAL_EVALUATION=1 swift test -c release --filter SkyDipGoalEvaluation
/// SKYDIP_FRESH_GOALS=1 swift test -c release --filter SkyDipGoalEvaluation
/// One controller attempt per synthetic task. The production decision loop
/// retains its normal recovery behavior. Model quality is reported separately
/// from test assertions, which only check the harness and its isolation.
@Suite(.serialized)
@MainActor
struct SkyDipGoalEvaluation {
    @Test func spokenAndTypedGoalsEnterTheProductionRoute() {
        #expect(SyntheticEvaluation.routingErrors().isEmpty)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKYDIP_GOAL_EVALUATION"] == "1"))
    func firstAttempts() async throws {
        try await SyntheticEvaluation().run(fresh: false)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKYDIP_FRESH_GOALS"] == "1"))
    func freshAttempts() async throws {
        try await SyntheticEvaluation().run(fresh: true)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKYDIP_CHALLENGE_GOALS"] == "1"))
    func challengeAttempts() async throws {
        try await SyntheticEvaluation().run(fresh: false, challenge: true)
    }
}
