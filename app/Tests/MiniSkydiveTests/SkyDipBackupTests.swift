import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

@MainActor
struct SkyDipBackupTests {
    private let window = SkyDipTarget(pid: 70, bundleID: "com.apple.Safari", windowTitle: "Example", bounds: .zero)
    private let primary = CloudAccess(route: .sail, key: "fake-sail", balance: "4")
    private let text = CloudAccess(route: .vultr, key: "fake-vultr", balance: "Free")
    private let third = CloudAccess(route: .vercel, key: "vck_fake", balance: "4")

    private func prepared(_ simulate: @escaping (JSONObject) async throws -> JSONObject) -> Desk {
        let input = SkyDipInput(observe: { self.window }) { _, _, _ in
            Issue.record("Provider routing cannot dispatch desktop input")
            return .unavailable
        }
        let desk = Desk(input: input)
        desk.drive = true
        desk.route = primary.route
        desk.cloudAccess = primary
        desk.consent = true
        desk.backups = [text, third]
        desk.testSurface = { .init(target: $0, candidates: [], pointer: .zero, visibleText: []) }
        desk.syntheticReason = simulate
        desk.activeProgress = SkyDipProgress(start: window, steps: [.goal("Read the title")])
        return desk
    }

    private func awaitReview(_ desk: Desk) async throws -> Review {
        for _ in 0..<100 where desk.review == nil { try await Task.sleep(for: .milliseconds(3)) }
        return try #require(desk.review)
    }

    @Test func reviewedBackupOrderAndCooldownSkipExactlyTheBusyOrigins() async throws {
        var providers = [String]()
        let desk = prepared { packet in
            let profile = try #require(packet["profile"] as? JSONObject)
            let route = try #require(profile["provider"] as? String)
            providers.append(route)
            #expect(packet["jpeg"] == nil && packet["prompt"] as? String == "sample")
            let keys = ["sail": self.primary.key, "vultr": self.text.key, "vercel": self.third.key]
            #expect(keys[route] == profile["api_key"] as? String)
            if route != "vercel" { throw SkyError("Limit", retryAfter: 60) }
            return ["answer": "{}"]
        }
        defer { desk.stop() }
        let work = Task { try await desk.remote("sample", effort: "low", target: window, scope: desk.interaction) }
        let review = try await awaitReview(desk)
        #expect(providers.isEmpty && review.title.contains("Sail"))
        #expect(review.details.contains("Vultr") && review.details.contains("Vercel"))
        desk.resolve(true)
        _ = try await work.value
        #expect(providers == ["sail", "vultr", "vercel"] && desk.responseRoute == .vercel)
        #expect(desk.route == .sail && desk.cloudAccess?.id == primary.id)
        _ = try await desk.remote("sample", effort: "low", target: window, scope: desk.interaction)
        #expect(providers == ["sail", "vultr", "vercel", "vercel"])
    }

    @Test func deniedReviewNeverFallsThroughAndStaleRoutesCannotInheritConsent() async throws {
        let desk = prepared { _ in Issue.record("No consent"); return [:] }
        defer { desk.stop() }
        let work = Task { try await desk.remote("sample", effort: "low", target: window, scope: desk.interaction) }
        _ = try await awaitReview(desk)
        desk.resolve(false)
        await #expect(throws: CancellationError.self) { _ = try await work.value }
        let again = Task { try await desk.remote("sample", effort: "low", target: window, scope: desk.interaction) }
        _ = try await awaitReview(desk)
        desk.backups = [third]
        desk.resolve(true)
        await #expect(throws: SkyDipBlock.changed) { _ = try await again.value }
    }

    @Test func imageAndUncertainFailuresNeverMoveToAnotherProvider() async throws {
        for withImage in [true, false] {
            var attempts = 0
            let desk = prepared { packet in
                attempts += 1
                #expect((packet["profile"] as? JSONObject)?["provider"] as? String == "sail")
                #expect((packet["jpeg"] != nil) == withImage)
                throw SkyError("Unavailable", retryAfter: withImage ? 10 : nil)
            }
            defer { desk.stop() }
            desk.images = true
            desk.shareWindow = true
            let work = Task { try await desk.remote("sample", effort: "low", target: window,
                                                    scope: desk.interaction, crop: withImage ? Data([1]) : nil) }
            _ = try await awaitReview(desk)
            desk.includeCrop = withImage
            desk.resolve(true)
            await #expect(throws: SkyError.self) { _ = try await work.value }
            #expect(attempts == 1)
        }
    }

    @Test func localPolicyBlocksRestorationBeforeCredentialOrNetworkAccess() async throws {
        let name = "SkyDip-check-\(UUID().uuidString)"
        let prefs = try #require(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        CloudEnrollment.remember(primary, approved: true, defaults: prefs)
        CloudEnrollment.allowBackup(.vultr, enabled: true, defaults: prefs)
        let desk = Desk(service: Service(localOnly: true))
        try desk.restoreCloud(prefs) { _ in Issue.record("No read"); return nil }
        #expect(!desk.consent && desk.route == .local && desk.backups.isEmpty)
        desk.route = .sail
        desk.consent = true
        desk.cloudAccess = primary
        desk.checkCloudProfile()
        #expect(desk.review == nil && !desk.working)
        for method in ["reason", "sail.check", "vercel.check", "vultr.check"] {
            do {
                _ = try await desk.service.call(method, [:])
                Issue.record("Expected local denial")
            } catch let error as SkyError { #expect(error.message.contains("Local only")) }
        }
        #expect(CloudEnrollment.selected(prefs) == .sail)
        #expect(CloudEnrollment.approvedBackups(prefs) == [.vultr])
    }
}
