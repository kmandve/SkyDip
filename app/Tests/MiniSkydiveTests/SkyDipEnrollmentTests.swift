import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

@MainActor
struct SkyDipEnrollmentTests {
    @Test func backupEnrollmentCannotReplacePrimaryOrSurviveFailedStorage() throws {
        let domain = "SkyDip-enrollment-\(UUID().uuidString)"
        let prefs = try #require(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain) }
        let sail = CloudAccess(route: .sail, key: "fake-primary", balance: "2")
        let backup = CloudAccess(route: .vultr, key: "fake-backup", balance: "Free")
        let unknown = CloudAccess(route: .vultr, key: "fake-unknown", balance: "—")
        var writes = [String]()
        func store(_ item: CloudAccess) { writes.append(item.route.id) }
        #expect(throws: SkyDipBlock.invalid) { try CloudEnrollment.enroll(backup, defaults: prefs, store: store) }
        try CloudEnrollment.enroll(sail, defaults: prefs, store: store)
        #expect(throws: SkyDipBlock.invalid) { try CloudEnrollment.enroll(unknown, defaults: prefs, store: store) }
        #expect(throws: SkyDipBlock.changed) {
            try CloudEnrollment.enroll(backup, defaults: prefs) { _ in throw SkyDipBlock.changed }
        }
        #expect(writes == ["sail"] && CloudEnrollment.approvedBackups(prefs).isEmpty)
        try CloudEnrollment.enroll(backup, defaults: prefs, store: store)
        #expect(writes == ["sail", "vultr"])
        #expect(CloudEnrollment.selected(prefs) == .sail)
        #expect(CloudEnrollment.approvedBackups(prefs) == [.vultr])
        let desk = Desk(service: Service(localOnly: false))
        try desk.restoreCloud(prefs) { $0 == .sail ? sail.key : backup.key }
        #expect(desk.route == .sail && desk.backups.map(\.route) == [.vultr])
        #expect(!desk.shareWindow && !desk.listening)
        #expect(!String(describing: prefs.persistentDomain(forName: domain)).contains("fake-"))
    }

    @Test func lockAndResumeNeverSilentlyRevokeOrRegrantConsent() throws {
        let domain = "SkyDip-test-\(UUID().uuidString)"
        let prefs = try #require(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain) }
        let desk = Desk(service: Service(localOnly: false))
        let access = CloudAccess(route: .sail, key: "sk-test-no-network", balance: "4")
        desk.route = .sail
        desk.cloudAccess = access
        desk.savedAccessID = access.id
        desk.changeConsent(true, defaults: prefs)
        #expect(CloudEnrollment.selected(prefs) == .sail && desk.consent)
        desk.privacyPause()
        #expect(CloudEnrollment.selected(prefs) == .sail && !desk.consent)
        try desk.restoreCloud(prefs) { _ in Issue.record("No credential read while paused"); return nil }
        desk.paused = false
        try desk.restoreCloud(prefs) { _ in access.key }
        #expect(desk.consent && desk.route == .sail && !desk.shareWindow && !desk.listening)
        desk.changeConsent(false, defaults: prefs)
        #expect(CloudEnrollment.selected(prefs) == nil && !desk.consent)
        try desk.restoreCloud(prefs) { _ in Issue.record("No credential read after opting out"); return nil }
    }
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
        let desk = Desk(service: Service(localOnly: false))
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
        let desk = Desk(service: Service(localOnly: false))
        try desk.restoreCloud(prefs) { _ in nil }
        #expect(desk.route == .local && desk.cloudAccess == nil && !desk.working)
        #expect(!desk.listening && !desk.consent)
    }
}
