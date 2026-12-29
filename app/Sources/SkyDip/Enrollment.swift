import AppKit
import Foundation
import MiniSkydiveKit

enum CloudEnrollment {
    private static let last = "RememberedFreeRoute"
    private static let remaining = "LastBalance"
    private static let secondary = "ApprovedTextBackups.v1"

    static func approvedBackups(_ defaults: UserDefaults = .standard) -> [Route] {
        let providers = Set(defaults.stringArray(forKey: secondary) ?? [])
        // Try the zero-price route before spending promotional credit.
        return [Route.vultr, .sail, .vercel].filter { providers.contains($0.id) && $0 != selected(defaults) }
    }

    static func allowBackup(_ provider: Route, enabled: Bool, defaults: UserDefaults = .standard) {
        guard provider != .local, provider != selected(defaults) else { return }
        var allowed = Set(approvedBackups(defaults).map(\.id))
        if enabled { allowed.insert(provider.id) } else { allowed.remove(provider.id) }
        defaults.set(allowed.sorted(), forKey: secondary)
    }

    static func remember(_ access: CloudAccess, approved: Bool, defaults: UserDefaults = .standard) {
        guard approved, access.route != .local else { clear(defaults); return }
        if selected(defaults) != access.route { defaults.removeObject(forKey: secondary) }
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
        defaults.removeObject(forKey: secondary)
        defaults.removeObject(forKey: last)
        defaults.removeObject(forKey: remaining)
    }

    /// Never accept a key in argv, a URL, or the process environment. The
    /// input pipe must close before the Python child is launched.
    @MainActor static func read(_ route: Route) async throws -> CloudAccess {
        guard !SkyDipPolicy.localOnly else { throw SkyError(SkyDipPolicy.blocked) }
        guard route == .sail || route == .vultr, isatty(STDIN_FILENO) == 0 else {
            throw SkyError("Provide the key through a private pipe.")
        }
        var input = Data()
        defer { input.resetBytes(in: 0..<input.count) }
        while let piece = try FileHandle.standardInput.read(upToCount: 1026), !piece.isEmpty {
            guard input.count + piece.count <= 1026 else { throw SkyDipBlock.invalid }
            input.append(piece)
        }
        guard let raw = String(data: input, encoding: .utf8) else { throw SkyDipBlock.invalid }
        let service = Service()
        defer { service.stop() }
        return try await CloudAccess.check(route, raw) { method, packet in
            try await service.call(method, packet)
        }
    }

    static func enroll(_ access: CloudAccess, defaults: UserDefaults = .standard,
                       store: (CloudAccess) throws -> Void = Credentials.insertOrVerify) throws {
        switch access.route {
        case .sail:
            try store(access)
            remember(access, approved: true, defaults: defaults)
        case .vultr:
            guard selected(defaults) == .sail, access.balance == "Free",
                  access.route.model == "deepseek-v4.1-flash-1214:free" else { throw SkyDipBlock.invalid }
            try store(access)
            allowBackup(.vultr, enabled: true, defaults: defaults)
        default: throw SkyDipBlock.invalid
        }
    }
}

extension Desk {
    /// Privacy pause discards the active credential. Only a deliberate
    /// change in Settings should edit the user's saved enrollment.
    func changeConsent(_ enabled: Bool, defaults: UserDefaults = .standard) {
        guard !service.localOnly, !paused, let access = cloudAccess,
              access.route == route, enabled != consent else { return }
        consent = enabled
        if enabled {
            if access.id == savedAccessID { CloudEnrollment.remember(access, approved: true, defaults: defaults) }
            status = "DeepSeek ready via \(route.rawValue)."
        } else {
            CloudEnrollment.clear(defaults)
            backups.removeAll()
            taskSharing = nil
            stop("Cloud disabled.")
        }
    }

    func restoreCloud(_ defaults: UserDefaults = .standard,
                      read: (Route) -> String? = { Credentials.get($0.id, CloudAccess.account) }) throws {
        // This restores an explicitly remembered account. Recheck actual
        // rates and balance before each paid-in-credits call in the service.
        guard !service.localOnly, !paused, let provider = CloudEnrollment.selected(defaults),
              let saved = read(provider) else { return }
        let key = try CloudAccess.validated(saved, for: provider)
        route = provider
        cloudAccess = CloudAccess(route: provider, key: key, balance: CloudEnrollment.balance(defaults))
        savedAccessID = cloudAccess?.id
        consent = true
        cloudMessage = "Saved in Keychain. Free access is checked before each request."
        backups = CloudEnrollment.approvedBackups(defaults).compactMap { backup in
            guard let raw = read(backup), let key = try? CloudAccess.validated(raw, for: backup) else {
                cloudMessage = "No usable \(backup.rawValue) key. Other connections remain available."
                return nil
            }
            return CloudAccess(route: backup, key: key, balance: "—")
        }
    }

    func setBackup(_ backup: Route, enabled: Bool, defaults: UserDefaults = .standard,
                   read: (Route) -> String? = { Credentials.get($0.id, CloudAccess.account) }) {
        guard !service.localOnly, !working, !paused, review == nil, consent, !checkingAccess,
              let access = cloudAccess, access.route == route, savedAccessID == access.id,
              CloudEnrollment.selected(defaults) == route, backup != .local, backup != route else { return }
        if enabled {
            guard let saved = read(backup), let key = try? CloudAccess.validated(saved, for: backup) else {
                cloudMessage = "Connect and save \(backup.rawValue) first, then return here to enable it."
                return
            }
            backups.removeAll { $0.route == backup }
            backups.append(CloudAccess(route: backup, key: key, balance: "—"))
        } else {
            backups.removeAll { $0.route == backup }
            service.stop()
        }
        taskSharing = nil
        CloudEnrollment.allowBackup(backup, enabled: enabled, defaults: defaults)
        let order = CloudEnrollment.approvedBackups(defaults)
        backups = order.compactMap { route in backups.first { $0.route == route } }
        cloudMessage = enabled ? "Added \(backup.rawValue) for text after a rate limit." :
            "Removed \(backup.rawValue) from backups. Its saved key is unchanged."
    }

    func restorePreferences(_ prefs: UserDefaults = .standard,
                            read: (Route) -> String? = { Credentials.get($0.id, CloudAccess.account) }) {
        nicknames = AppNickname.saved(prefs)
        drive = prefs.object(forKey: "AllowControl") as? Bool ?? AXIsProcessTrusted()
        direct = drive && prefs.bool(forKey: "DirectControl")
        showsCursor = prefs.object(forKey: "ShowAgentCursor") as? Bool ?? true
        quietSpeech = prefs.object(forKey: "QuietVoiceBoost") as? Bool ?? true
        compareVoice = prefs.bool(forKey: "WhisperCompare")
        images = (prefs.object(forKey: "WindowVision") as? Bool ?? CGPreflightScreenCaptureAccess())
        reviewPerTask = prefs.object(forKey: "ReviewPerTask") as? Bool ?? true
        localFallback = prefs.object(forKey: "LocalFallback") as? Bool ?? true
        aloud = prefs.bool(forKey: "ReadAloud")
        do { try restoreCloud(prefs, read: read) }
        catch { cloudMessage = "Couldn’t restore the key. Reconnect in Reasoning." }
        if drive && !AXIsProcessTrusted() { status = "Allow Accessibility in Settings to control other apps." }
    }

    func rememberPreferences(_ prefs: UserDefaults = .standard) {
        guard !paused else { return }
        prefs.set(drive, forKey: "AllowControl")
        prefs.set(direct && drive, forKey: "DirectControl")
        prefs.set(showsCursor, forKey: "ShowAgentCursor")
        prefs.set(quietSpeech, forKey: "QuietVoiceBoost")
        prefs.set(compareVoice, forKey: "WhisperCompare")
        prefs.set(images, forKey: "WindowVision")
        prefs.set(reviewPerTask, forKey: "ReviewPerTask")
        prefs.set(localFallback, forKey: "LocalFallback")
        prefs.set(aloud, forKey: "ReadAloud")
    }
}
