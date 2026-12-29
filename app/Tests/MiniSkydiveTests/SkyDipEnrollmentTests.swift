import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

@MainActor
struct SkyDipEnrollmentTests {
    @Test func rememberedAccessContainsNoCredentials() throws {
        let domain = "SkyDip-test-\(UUID().uuidString)"
        let prefs = try #require(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain) }
        let key = "sk-made-up-key"
        let access = CloudAccess(route: .sail, key: key, balance: "4.87")
        CloudEnrollment.remember(access, approved: false, defaults: prefs)
        #expect(CloudEnrollment.selected(prefs) == nil)
        CloudEnrollment.remember(access, approved: true, defaults: prefs)
        #expect(CloudEnrollment.selected(prefs) == .sail)
        #expect(!String(describing: prefs.persistentDomain(forName: domain)).contains(key))
        let desk = Desk()
        try desk.restoreCloud(prefs) { route in
            #expect(route == .sail)
            return key
        }
        #expect(desk.route == .sail && desk.consent && desk.cloudAccess?.key == key)
        #expect(!desk.working && !desk.images && !desk.shareWindow && !desk.listening)
        CloudEnrollment.clear(prefs)
        #expect(CloudEnrollment.selected(prefs) == nil)
        desk.privacyPause()
        #expect(desk.cloudAccess == nil && !desk.consent)
    }

    @Test func missingKeyStaysLocal() throws {
        let domain = "SkyDip-test-\(UUID().uuidString)"
        let prefs = try #require(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain) }
        let access = CloudAccess(route: .sail, key: "sk-mock", balance: "3")
        CloudEnrollment.remember(access, approved: true, defaults: prefs)
        let desk = Desk()
        try desk.restoreCloud(prefs) { _ in nil }
        #expect(desk.route == .local && desk.cloudAccess == nil && !desk.working)
        #expect(!desk.listening && !desk.consent)
    }
}
