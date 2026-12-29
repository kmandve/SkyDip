import AppKit
import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

@MainActor
struct SkyDipCloudTests {
    @Test func vultrFreeRequiresPinnedModelAndActiveKey() async throws {
        let access = try await CloudAccess.check(.vultr, "vultr-test-key") { method, data in
            #expect(method == "vultr.check" && data.keys.count == 1)
            return ["model": "deepseek-v4.1-flash-1214:free", "free": true]
        }
        #expect(access.route == .vultr && !access.route.permitsWindow)
        #expect(Route.sail.permitsWindow && Route.vercel.permitsWindow)
        await #expect(throws: SkyDipBlock.invalid) {
            try await CloudAccess.check(.vultr, "vultr-test-key") { _, _ in
                ["model": "deepseek-v4.1-flash-1214", "free": true]
            }
        }
        await #expect(throws: SkyDipBlock.invalid) {
            try await CloudAccess.check(.vultr, "vultr-test-key") { _, _ in
                ["model": Route.vultr.model, "free": false]
            }
        }
    }
    @Test func accessCheckSendsOnlyTheKey() async throws {
        let access = try await CloudAccess.check(.vercel, "  vck_testFixture\n") { method, data in
            #expect(method == "vercel.check")
            #expect(data.keys.count == 1)
            #expect(data["api_key"] as? String == "vck_testFixture")
            return ["model": Route.vercel.model, "balance": "4.99"]
        }
        #expect(access.balance == "4.99" && access.key == "vck_testFixture")
    }

    @Test func rejectsWrongKeyTypeBeforeSending() async {
        for invalid in ["", "sk-test", "vck_", "vck_test fixture", "vck_test\nsecond", String(repeating: "vck_a", count: 210)] {
            await #expect(throws: SkyError.self) {
                try await CloudAccess.check(.vercel, invalid) { _, _ in
                    Issue.record("Invalid key reached transport")
                    return [:]
                }
            }
        }
    }

    @Test func rejectsUnexpectedMetadata() async {
        for amount in ["0", "5.1", "-1", "4.10 dollars", "NaN", ""] {
            await #expect(throws: SkyDipBlock.invalid) {
                try await CloudAccess.check(.vercel, "vck_fixture") { _, _ in
                    ["model": Route.vercel.model, "balance": amount]
                }
            }
        }
        await #expect(throws: SkyDipBlock.invalid) {
            try await CloudAccess.check(.vercel, "vck_fixture") { _, _ in ["model": "other", "balance": "5"] }
        }
    }

    @Test func sampleReviewIsIsolatedAndPauseDropsSession() async throws {
        let desk = Desk(input: SkyDipInput(observe: { nil }) { _, _, _ in .init(.denied, "Unavailable") },
                        service: Service(localOnly: false))
        desk.route = .vercel
        desk.cloudAccess = .init(route: .vercel, key: "vck_private_fixture", balance: "4.99")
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
        #expect(desk.route == .local && desk.cloudAccess == nil && !desk.consent)
        #expect(desk.review == nil && !desk.working && desk.spending == "No cloud requests")
    }

    @Test func sailUsesOnlyTheKeyAndAcceptsStarterBonuses() async throws {
        let profile = try await CloudAccess.check(.sail, " sk-fake-sail\n") { method, data in
            #expect(method == "sail.check" && data.keys.count == 1)
            #expect(data["api_key"] as? String == "sk-fake-sail")
            return ["model": "deepseek-ai/DeepSeek-V4.1-Flash-1214", "balance": "6"]
        }
        #expect(profile.route == .sail && profile.balance == "6")
        for key in ["", "vck_example", "x y z", "some\ntext"] {
            await #expect(throws: SkyError.self) {
                try await CloudAccess.check(.sail, key) { _, _ in
                    Issue.record("Unrelated key left this Mac")
                    return [:]
                }
            }
        }
    }

    @Test func pasteIsExplicitAndNeverStartsInference() {
        let desk = Desk()
        desk.route = .sail
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("  sk-sample-key\n", forType: .string)
        desk.pasteKey(from: pasteboard)
        #expect(desk.credential == "sk-sample-key")
        #expect(!desk.working && !desk.consent && desk.cloudAccess == nil)
        pasteboard.clearContents()
        pasteboard.setString("this is not an API key", forType: .string)
        desk.pasteKey(from: pasteboard)
        #expect(desk.credential == "sk-sample-key")
        #expect(!desk.cloudMessage.isEmpty && !desk.cloudMessage.contains("this is not"))
        desk.privacyPause()
        #expect(desk.credential.isEmpty)
    }
}
