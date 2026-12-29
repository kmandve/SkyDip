import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

@MainActor
struct SkyDipVercelTests {
    @Test func accessCheckSendsOnlyTheKey() async throws {
        let access = try await VercelAccess.check("  vck_testFixture\n") { method, data in
            #expect(method == "vercel.check")
            #expect(data.keys.count == 1)
            #expect(data["api_key"] as? String == "vck_testFixture")
            return ["model": VercelAccess.model, "balance": "4.99"]
        }
        #expect(access.balance == "4.99" && access.key == "vck_testFixture")
    }

    @Test func rejectsWrongKeyTypeBeforeSending() async {
        for invalid in ["", "sk-test", "vck_", "vck_test fixture", "vck_test\nsecond", String(repeating: "vck_a", count: 210)] {
            await #expect(throws: SkyError.self) {
                try await VercelAccess.check(invalid) { _, _ in
                    Issue.record("Invalid key reached transport")
                    return [:]
                }
            }
        }
    }

    @Test func rejectsUnexpectedMetadata() async {
        for amount in ["0", "5.1", "-1", "4.10 dollars", "NaN", ""] {
            await #expect(throws: SkyDipBlock.invalid) {
                try await VercelAccess.check("vck_fixture") { _, _ in
                    ["model": VercelAccess.model, "balance": amount]
                }
            }
        }
        await #expect(throws: SkyDipBlock.invalid) {
            try await VercelAccess.check("vck_fixture") { _, _ in ["model": "other", "balance": "5"] }
        }
    }

    @Test func sampleReviewIsIsolatedAndPauseDropsSession() async throws {
        let desk = Desk(input: SkyDipInput(observe: { nil }) { _, _, _ in .init(.denied, "Unavailable") })
        desk.route = .vercel
        desk.vercelAccess = .init(key: "vck_private_fixture", balance: "4.99")
        desk.caption = "private fixture"
        desk.checkCloudProfile()
        #expect(!desk.working && !desk.consent)
        desk.consent = true
        desk.checkCloudProfile()
        for _ in 0..<100 where desk.review == nil { try await Task.sleep(for: .milliseconds(5)) }
        let review = try #require(desk.review)
        #expect(review.details.contains("Blue costs 18") && !review.details.contains("private"))
        #expect(review.crop == nil && review.accept == "Share once")
        let task = desk.task
        desk.privacyPause()
        await task?.value
        #expect(desk.route == .local && desk.vercelAccess == nil && !desk.consent)
        #expect(desk.review == nil && !desk.working && desk.spending == "No cloud requests")
    }
}
