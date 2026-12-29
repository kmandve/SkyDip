import Foundation
import Testing
@testable import MiniSkydiveKit

struct SkyDipAudioRecoveryTests {
    @Test func boundedStallRecoveryRequiresMissingCallbacks() {
        var health = SkyDipAudioHealth()
        health.started(at: 10)
        #expect(!health.stalled(at: 13.4))
        #expect(health.stalled(at: 13.6))
        health.received(at: 13.6)
        #expect(!health.stalled(at: 15))
        #expect(health.stalled(at: 18))
        #expect(health.nextDelay(at: 18) == 0.25)
        #expect(health.nextDelay(at: 20) == 0.50)
        #expect(health.nextDelay(at: 21) == 1)
        #expect(health.nextDelay(at: 23) == nil)
        #expect(health.nextDelay(at: 60) == 0.25)
    }
}
