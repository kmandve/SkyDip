import AppKit
import ApplicationServices
import Foundation

/// A window identity, in global Quartz points. Real observations also carry the
/// window's AX identity so two same-title windows cannot be interchanged.
public struct SkyDipTarget: Equatable, @unchecked Sendable {
    public let pid: pid_t
    public let bundleID: String
    public let windowTitle: String
    public let bounds: CGRect
    let window: AXUIElement?

    public init(pid: pid_t, bundleID: String, windowTitle: String, bounds: CGRect) {
        self.init(pid: pid, bundleID: bundleID, windowTitle: windowTitle, bounds: bounds, window: nil)
    }

    init(pid: pid_t, bundleID: String, windowTitle: String, bounds: CGRect, window: AXUIElement?) {
        self.pid = pid
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.bounds = bounds
        self.window = window
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.windowTitle == rhs.windowTitle && lhs.sameWindow(as: rhs)
    }

    public func sameWindow(as rhs: Self) -> Bool {
        bounds == rhs.bounds && sameIdentity(as: rhs)
    }

    /// A named step may be resolved again after a resize. A coordinate or
    /// previous observation must still match its original geometry.
    public func sameIdentity(as rhs: Self) -> Bool {
        guard pid == rhs.pid, bundleID == rhs.bundleID else { return false }
        switch (window, rhs.window) {
        case (nil, nil): return bounds == rhs.bounds
        case let (a?, b?): return CFEqual(a, b)
        default: return false
        }
    }
}

public struct SkyDipResult: Equatable, Sendable {
    public enum Status: String, Sendable { case verified, denied, cancelled, unknown }
    public let status: Status
    public let message: String
    public var verified: Bool { status == .verified }

    public init(_ status: Status, _ message: String) {
        self.status = status
        self.message = message
    }

    static let stopped = Self(.cancelled, "Stopped.")
    static let stale = Self(.denied, "The active window changed. Please try again.")
    static let unavailable = Self(.denied, "This action isn't available here.")
    static let unconfirmed = Self(.unknown, "I couldn't verify the result. Check it before continuing.")
}

/// All effects, including those originating in the model, pass through this queue.
/// Cancellation never waits behind queued work, AX observation or model output.
public final class SkyDipInput: @unchecked Sendable {
    let queue = DispatchQueue(label: "SkyDip.input", qos: .userInitiated)
    private let lock = NSLock()
    private var epoch: UInt64 = 0
    // Only the serial queue accesses receipts. The old epoch is rejected even
    // after its receipts are gone. A full epoch fails closed instead of evicting IDs.
    private var receiptEpoch: UInt64 = 0
    private var receipts: [UUID: SkyDipResult] = [:]
    let observe: (pid_t?) -> SkyDipTarget?
    private let perform: (SkyDipCommand, SkyDipTarget?, SkyDipPermit) -> SkyDipResult

    private let fixtureApps: Set<String>
    let enumerateWindows: (String?, @escaping () -> Bool) -> [SkyDipWindow]

    public init() {
        fixtureApps = []
        enumerateWindows = { app, valid in SkyDipDesktop.windows(bundle: app, scopedPID: nil, valid: valid) }
        self.observe = SkyDipDesktop.target(matching:)
        self.perform = SkyDipDesktop.perform
    }

    /// Native test runs may affect only the disposable instance, even if a
    /// second copy of the same app is running under the same bundle ID.
    init(scopedPID: pid_t, only: SkyDipCommand? = nil, stillAllowed: @escaping () -> Bool = { true }) {
        fixtureApps = []
        enumerateWindows = { app, valid in SkyDipDesktop.windows(bundle: app, scopedPID: scopedPID, valid: valid) }
        observe = { _ in SkyDipDesktop.target(matching: scopedPID) }
        perform = { command, target, permit in
            guard stillAllowed(), only == nil || only == command else { return .unavailable }
            if case .openApp(let bundle) = command, target == nil {
                return SkyDipDesktop.activate(bundle, permit, existingPID: scopedPID)
            }
            guard let target, target.pid == scopedPID else { return .stale }
            if case .raiseWindow(let selected) = command, selected.pid != scopedPID { return .stale }
            switch command {
            case .openApp, .calculate, .quitApp, .web: return .unavailable
            default: return SkyDipDesktop.perform(command, target, permit)
            }
        }
    }

    /// Isolated fixture path. A supplied observer and executor replace both native hooks.
    public init(fixtureApps: Set<String> = [], windows: [SkyDipWindow] = [], observe: @escaping () -> SkyDipTarget?,
                perform: @escaping (SkyDipCommand, SkyDipTarget?, @escaping () -> Bool) -> SkyDipResult) {
        self.fixtureApps = fixtureApps
        self.enumerateWindows = { bundle, _ in windows.filter { bundle == nil || bundle == $0.target.bundleID } }
        self.observe = { _ in observe() }
        self.perform = { command, target, permit in
            perform(command, target, { permit.active })
        }
    }

    public var generation: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return epoch
    }

    public func cancel() { invalidate(nil) }

    private func invalidate(_ expected: UInt64?) {
        lock.lock()
        defer { lock.unlock() }
        if expected == nil || epoch == expected { epoch &+= 1 }
    }

    /// The last cancellation check and the native post form one atomic operation.
    /// Keep slow AX reads, launches and verification outside this critical section.
    fileprivate func issue(_ expected: UInt64, before deadline: TimeInterval, _ send: () -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard expected == epoch, ProcessInfo.processInfo.systemUptime < deadline else { return false }
        send()
        return true
    }

    public func target() async -> SkyDipTarget? {
        let revision = generation
        return await withCheckedContinuation { continuation in
            queue.async {
                let target = self.generation == revision ? self.observe(nil) : nil
                continuation.resume(returning: self.generation == revision ? target : nil)
            }
        }
    }

    public func execute(_ command: SkyDipCommand, target: SkyDipTarget?, generation: UInt64,
                        id: UUID = UUID(), deadline: TimeInterval = .infinity,
                        observeDispatch: ((SkyDipDispatch) -> Void)? = nil) async -> SkyDipResult {
        let expires = ProcessInfo.processInfo.systemUptime + 1
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                queue.async {
                    let permit = SkyDipPermit(owner: self, generation: generation, deadline: deadline, observe: observeDispatch)
                    guard permit.active else { return continuation.resume(returning: .stopped) }
                    if self.receiptEpoch != generation {
                        self.receiptEpoch = generation
                        self.receipts.removeAll(keepingCapacity: true)
                    }
                    if let result = self.receipts[id] {
                        return continuation.resume(returning: result)
                    }
                    guard self.receipts.count < 2048 else {
                        return continuation.resume(returning: .unavailable)
                    }
                    let result: SkyDipResult
                    if ProcessInfo.processInfo.systemUptime > expires {
                        result = .stale
                    } else {
                        result = self.dispatch(command, target, permit)
                    }
                    self.receipts[id] = result
                    continuation.resume(returning: permit.active ? result : .stopped)
                }
            }
        }, onCancel: { [weak self] in self?.invalidate(generation) })
    }

    private func dispatch(_ command: SkyDipCommand, _ target: SkyDipTarget?,
                          _ permit: SkyDipPermit) -> SkyDipResult {
        switch command {
        case .windows: return .unavailable
        case .reviewed(let binding):
            guard binding.matches(target, permit) else { return .stale }
        case .raiseWindow(let destination):
            guard destination.pid > 0, SkyDipControls.allows(destination.bundleID) else { return .unavailable }
        case .stop, .pause, .clearMarks: return .unavailable // handled in the app
        case .blocked(let reason): return SkyDipResult(.denied, reason)
        case .openApp(let bundle):
            guard fixtureApps.contains(bundle) || SkyDipApplications.allowed(bundle) else { return .unavailable }
        case .closeWindow(let bundle):
            guard let target, bundle == nil || target.bundleID == bundle else {
                return .init(.denied, "Bring the window you want to close to the front.")
            }
        case .selectProfile(let profile, let owner):
            guard target?.bundleID == "com.google.Chrome" else { return .unavailable }
            switch profile {
            case .owner: guard Self.safeLabel(owner) else { return .init(.denied, "Add your profile name in Settings.") }
            case .named(let name): guard Self.safeLabel(name) else { return .unavailable }
            }
        case .quitApp(let bundle):
            guard target?.bundleID == bundle, SkyDipApplications.allowed(bundle) else {
                return .init(.denied, "Bring the app you want to quit to the front.")
            }
        case .calculate(let a, let b):
            guard SkyDipCommand.validProduct(a, b) else { return .unavailable }
        case .draft(let text):
            guard SkyDipCommand.validDraft(text) else { return .unavailable }
        case .find(let query):
            guard query.isEmpty || (query.count <= 160 && SkyDipCommand.validDraft(query)) else { return .unavailable }
        case .click(let point, let label):
            guard target?.bounds.contains(point) == true, Self.safeLabel(label) else { return .unavailable }
        case .tap(let point, let label):
            guard let target, target.pid > 0, point.x.isFinite, point.y.isFinite,
                  target.bounds.contains(point), Self.safeLabel(label) else { return .unavailable }
        case .gesture(let gesture):
            guard let target, gesture.accepts(target) else { return .unavailable }
        case .replace(let snapshot, let text):
            guard snapshot.accepts(text, in: target) else { return .unavailable }
        case .press(let item):
            guard SkyDipControls.accepts(item, in: target, roles: SkyDipControls.pressable) else { return .unavailable }
        case .focus(let item):
            guard SkyDipControls.accepts(item, in: target, roles: SkyDipControls.fields) else { return .unavailable }
        case .fill(let item, let text):
            guard SkyDipControls.accepts(item, in: target, roles: SkyDipControls.fields),
                  SkyDipCommand.validDraft(text), !text.trimmingCharacters(in: .whitespaces).isEmpty
            else { return .unavailable }
        case .scroll(let count):
            guard count != 0, (-5...5).contains(count) else { return .unavailable }
        case .selectTab(let choice):
            guard choice.valid else { return .unavailable }
        case .nextTab, .previousTab, .newTab, .closeTab, .browserBack, .browserForward, .web: break
        }
        let action: SkyDipCommand
        let repeats: Int
        if case .scroll(let count) = command {
            action = .scroll(count.signum())
            repeats = abs(count)
        } else {
            action = command
            repeats = 1
        }
        var result: SkyDipResult = .unavailable
        for step in 0..<repeats {
            guard permit.active else { return .stopped }
            if let target {
                guard Self.allowedApp(target.bundleID, for: action), observe(target.pid) == target else {
                    return step > 0 ? .unconfirmed : .stale
                }
            } else {
                switch action {
                case .openApp, .calculate, .raiseWindow: break
                default: return .stale
                }
            }
            guard permit.active else { return .stopped }
            result = perform(action, target, permit)
            guard result.verified else { return step > 0 && permit.active ? .unconfirmed : result }
        }
        return result
    }

    static func allowedApp(_ bundle: String, for action: SkyDipCommand) -> Bool {
        let browser = SkyDipCommand.browsers.contains(bundle)
        switch action {
        case .openApp, .calculate, .raiseWindow: return true
        case .newTab, .find, .closeTab, .web, .browserBack, .browserForward: return browser
        case .selectProfile: return bundle == "com.google.Chrome"
        case .closeWindow(let id): return (id == nil || id == bundle) && SkyDipControls.allows(bundle)
        case .quitApp(let id): return id == bundle && bundle != "com.apple.finder" && SkyDipControls.allows(bundle)
        case .nextTab, .previousTab, .selectTab: return browser || bundle == "com.apple.finder"
        case .press, .focus, .fill, .replace, .tap, .gesture, .reviewed: return SkyDipControls.allows(bundle)
        case .draft:
            // Only apps with a plain, local document editor. In particular,
            // editable browser controls can include URL bars or JS consoles.
            return ["com.apple.TextEdit", "com.apple.Notes", "com.apple.mail"].contains(bundle)
        case .click, .scroll:
            return browser || SkyDipControls.allows(bundle)
        default: return false
        }
    }
}

/// Transient feedback after an input passed the final cancellation gate.
/// The indicator is not evidence of success. Nothing here contains user text.
public struct SkyDipDispatch: Sendable {
    public enum Kind: Sendable {
        case key, press, rightClick, doubleClick, focus, edit, hover, drag, scroll, select
    }
    public let instant: ContinuousClock.Instant
    public let point: CGPoint?
    public let kind: Kind
}

struct SkyDipPermit {
    let owner: SkyDipInput
    let generation: UInt64
    var deadline: TimeInterval = .infinity
    var observe: ((SkyDipDispatch) -> Void)? = nil
    var active: Bool { owner.generation == generation && ProcessInfo.processInfo.systemUptime < deadline }

    func issue(at point: CGPoint? = nil, kind: SkyDipDispatch.Kind = .key, _ send: () -> Void) -> Bool {
        guard let observe else { return owner.issue(generation, before: deadline, send) }
        var timestamp: ContinuousClock.Instant?
        let sent = owner.issue(generation, before: deadline) {
            timestamp = .now
            send()
        }
        // Never wait for the overlay or call the observer under the input lock.
        if let timestamp {
            observe(SkyDipDispatch(instant: timestamp, point: point, kind: kind))
        }
        return sent
    }
}
