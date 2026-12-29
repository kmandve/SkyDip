import AppKit
import Foundation
import MiniSkydiveKit

enum CloudEnrollment {
    private static let last = "RememberedFreeRoute"
    private static let remaining = "LastBalance"

    static func remember(_ access: CloudAccess, approved: Bool, defaults: UserDefaults = .standard) {
        guard approved, access.route != .local else { clear(defaults); return }
        defaults.set(access.route.id, forKey: last)
        defaults.set(access.balance, forKey: remaining)
    }

    static func selected(_ defaults: UserDefaults = .standard) -> Route? {
        Route.allCases.first { $0 != .local && $0.id == defaults.string(forKey: last) }
    }

    static func balance(_ defaults: UserDefaults) -> String {
        defaults.string(forKey: remaining) ?? "—"
    }

    static func clear(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: last)
        defaults.removeObject(forKey: remaining)
    }

    /// Never accept a key in argv, a URL, or the process environment. The
    /// input pipe must close before the Python child is launched.
    @MainActor static func readSail() async throws -> CloudAccess {
        guard isatty(STDIN_FILENO) == 0 else { throw SkyError("Provide the Sail key through a private pipe.") }
        var input = Data()
        defer { input.resetBytes(in: 0..<input.count) }
        while let piece = try FileHandle.standardInput.read(upToCount: 1026), !piece.isEmpty {
            guard input.count + piece.count <= 1026 else { throw SkyDipBlock.invalid }
            input.append(piece)
        }
        guard let raw = String(data: input, encoding: .utf8) else { throw SkyDipBlock.invalid }
        let service = Service()
        defer { service.stop() }
        return try await CloudAccess.check(.sail, raw) { method, packet in
            try await service.call(method, packet)
        }
    }

    @MainActor static func enrollSail() async throws {
        let access = try await readSail()
        if let existing = Credentials.get(Route.sail.id, CloudAccess.account), existing != access.key {
            throw SkyError("A different Sail key is already saved. Use Settings to change it.")
        }
        try Credentials.save(access.key, provider: access.route.id, account: CloudAccess.account)
        guard Credentials.get(access.route.id, CloudAccess.account) == access.key else {
            throw SkyError("The key could not be read back. Check Keychain access.")
        }
        remember(access, approved: true)
        print("Verified Sail promotional credit, DeepSeek access and Keychain readback.")
    }
}

extension Desk {
    /// Privacy pause discards the active credential. Only a deliberate
    /// change in Settings should edit the user's saved enrollment.
    func changeConsent(_ enabled: Bool, defaults: UserDefaults = .standard) {
        guard !paused, let access = cloudAccess, access.route == route, enabled != consent else { return }
        consent = enabled
        if enabled {
            if access.id == savedAccessID { CloudEnrollment.remember(access, approved: true, defaults: defaults) }
            status = "DeepSeek ready via \(route.rawValue)."
        } else {
            CloudEnrollment.clear(defaults)
            stop("Cloud disabled.")
        }
    }

    func restoreCloud(_ defaults: UserDefaults = .standard,
                      read: (Route) -> String? = { Credentials.get($0.id, CloudAccess.account) }) throws {
        // This restores an explicitly remembered account. Recheck actual
        // rates and balance before each paid-in-credits call in the service.
        guard !paused, let provider = CloudEnrollment.selected(defaults), let saved = read(provider) else { return }
        let key = try CloudAccess.validated(saved, for: provider)
        route = provider
        cloudAccess = CloudAccess(route: provider, key: key, balance: CloudEnrollment.balance(defaults))
        savedAccessID = cloudAccess?.id
        consent = true
        cloudMessage = "Saved in Keychain. Free access is checked before each request."
    }

    func restorePreferences(_ prefs: UserDefaults = .standard) {
        drive = prefs.object(forKey: "AllowControl") as? Bool ?? AXIsProcessTrusted()
        direct = drive && prefs.bool(forKey: "DirectControl")
        images = (prefs.object(forKey: "WindowVision") as? Bool ?? CGPreflightScreenCaptureAccess())
        reviewPerTask = prefs.object(forKey: "ReviewPerTask") as? Bool ?? true
        localFallback = prefs.object(forKey: "LocalFallback") as? Bool ?? true
        aloud = prefs.bool(forKey: "ReadAloud")
        do { try restoreCloud(prefs) }
        catch { cloudMessage = "Couldn’t restore the key. Reconnect in Reasoning." }
        if drive && !AXIsProcessTrusted() { status = "Allow Accessibility in Settings to control other apps." }
    }

    func rememberPreferences(_ prefs: UserDefaults = .standard) {
        guard !paused else { return }
        prefs.set(drive, forKey: "AllowControl")
        prefs.set(direct && drive, forKey: "DirectControl")
        prefs.set(images, forKey: "WindowVision")
        prefs.set(reviewPerTask, forKey: "ReviewPerTask")
        prefs.set(localFallback, forKey: "LocalFallback")
        prefs.set(aloud, forKey: "ReadAloud")
    }
}
