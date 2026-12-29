import AppKit
import ApplicationServices
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

/// Independent witness. Reads only static text in the front page of the
/// throwaway browser. Does not ask the agent, inspect the tab selection or
/// use window title / URL changes as evidence. No user data is exported.
private struct VisiblePage {
    let pid: pid_t
    let markers: [String]

    func marker() -> Int? {
        func read(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
            AXUIElementSetMessagingTimeout(node, 0.035)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success else { return nil }
            return value
        }
        let app = AXUIElementCreateApplication(pid)
        guard let window = read(app, "AXFocusedWindow"), CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        let root = window as! AXUIElement
        guard let title = read(root, "AXTitle") as? String, title.contains("SkyDip practice") else { return nil }
        var pages = Set<Int>(), seen = Set<CFHashCode>()
        var todo: [(AXUIElement, Bool)] = [(root, false)]
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(340))
        while let (item, inside) = todo.popLast() {
            guard seen.count < 420, ContinuousClock.now < deadline else { return nil }
            guard seen.insert(CFHash(item)).inserted, let role = read(item, "AXRole") as? String else { continue }
            if ["AXToolbar", "AXTabGroup", "AXMenuBar"].contains(role) { continue }
            let web = inside || role == "AXWebArea"
            if web, read(item, "AXHidden") as? Bool == true { continue }
            if web, role == "AXStaticText", let text = read(item, "AXValue") as? String,
               let i = markers.firstIndex(of: text) { pages.insert(i) }
            if let children = read(item, "AXChildren") as? [AXUIElement] {
                todo += children.map { ($0, web) }
            }
        }
        return pages.count == 1 ? pages.first : nil
    }
}

private final class UserTakeover: @unchecked Sendable {
    private let lock = NSLock()
    private var active = true
    func stop() { lock.withLock { active = false } }
    var allowed: Bool { lock.withLock { active } }
}

@Suite(.serialized)
@MainActor
struct SkyDipSameTitleTests {
    private static nonisolated let enabled = ProcessInfo.processInfo.environment["SKYDIP_SAME_TITLE"] == "disposable-foreground"
    private enum Stop: Error { case takeover, noMarker, launch, missingPack, preflight }

    @Test(.enabled(if: enabled))
    func independentPageReadback() async throws {
        let env = ProcessInfo.processInfo.environment
        let mode = env["SKYDIP_CHECK_INPUT"] ?? "held"
        let count = Int(env["SKYDIP_CHECK_COUNT"] ?? "1") ?? 0
        guard ["held", "handsfree", "typed"].contains(mode), (1...100).contains(count),
              let state = CGSessionCopyCurrentDictionary() as? [String: Any],
              state[kCGSessionOnConsoleKey as String] as? Bool == true,
              state["CGSSessionScreenIsLocked"] as? Bool != true, CGDisplayIsAsleep(CGMainDisplayID()) == 0,
              AXIsProcessTrusted(), CGPreflightPostEventAccess() else { throw Stop.preflight }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("SkyDip-check-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let profile = root.appendingPathComponent("Disposable")
        let child = Process()
        defer {
            if child.isRunning { child.terminate() }
            for _ in 0..<80 where child.isRunning { usleep(25_000) }
            if !child.isRunning { try? fm.removeItem(at: root) }
        }
        let markers = (0...1).map { _ in "Marker " + UUID().uuidString.prefix(8) }
        let page = root.appendingPathComponent("practice.html")
        // Only a fragment distinguishes the launch URLs. Drop that fragment
        // after painting so both tabs deliberately have the same URL too.
        let html = """
        <!doctype html><meta charset="utf-8"><title>SkyDip practice</title>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'">
        <body style="font:44px system-ui;margin:12%;background:#eef2ff;color:#253157"><main></main><script>
        const second = location.hash === '#two';
        document.querySelector('main').textContent = second ? '\(markers[1])' : '\(markers[0])';
        history.replaceState(null, '', location.href.split('#')[0]);
        </script>
        """
        try html.write(to: page, atomically: true, encoding: .utf8)
        let verifier = mode == "typed" ? nil : try SkyDipVoiceMatrix.voicePack()
        defer { verifier?.retire(immediate: true) }
        let factory = mode == "typed" ? nil : await SkyDipSpeech.installedAnalyzer(name: "Keiran Bell")
        if mode != "typed", factory == nil { throw Stop.missingPack }
        child.executableURL = URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
        child.arguments = ["--user-data-dir=" + profile.path, "--no-first-run", "--no-default-browser-check",
                           "--use-mock-keychain", "--password-store=basic",
                           "--disable-sync", "--disable-extensions", "--disable-background-networking",
                           "--disable-component-update", "--disable-default-apps", "--disable-breakpad",
                           "--no-pings", "--proxy-server=127.0.0.1:9", "--host-resolver-rules=MAP * ~NOTFOUND",
                           "--new-window", page.absoluteString + "#one", page.absoluteString + "#two"]
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        let gate = UserTakeover()
        var activeInput: SkyDipInput?
        let pointer = NSEvent.mouseLocation
        var taken: Bool { !gate.allowed }
        let monitor = try #require(NSEvent.addGlobalMonitorForEvents(matching:
            [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]) { event in
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != MiniSkydiveConstants.syntheticEventTag else { return }
            if event.type == .mouseMoved && hypot(NSEvent.mouseLocation.x - pointer.x, NSEvent.mouseLocation.y - pointer.y) < 10 { return }
            gate.stop()
            activeInput?.cancel()
        })
        defer { NSEvent.removeMonitor(monitor) }
        try await Task.sleep(for: .milliseconds(350))
        guard gate.allowed else { throw Stop.takeover }
        let started = ContinuousClock.now
        try child.run()
        let pid = child.processIdentifier
        let input = SkyDipInput(scopedPID: pid, only: .nextTab, stillAllowed: { gate.allowed })
        activeInput = input
        let desk = Desk(input: input)
        desk.drive = true
        desk.direct = false
        desk.images = false
        defer { desk.stop(); desk.mute() }
        let observer = VisiblePage(pid: pid, markers: markers)
        func focused() -> Bool {
            child.isRunning && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        }
        var initial: Int?
        while ContinuousClock.now < started.advanced(by: .seconds(10)) {
            guard child.isRunning, !taken else { throw Stop.takeover }
            if focused(), let target = await input.target(), target.pid == pid, target.bundleID == "com.google.Chrome",
               let lock = try? fm.destinationOfSymbolicLink(atPath: profile.appendingPathComponent("SingletonLock").path),
               lock.hasSuffix("-\(pid)") {
                SkyDipInput.prepareBrowser(target)
                if let index = observer.marker() { initial = index; break }
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        guard var before = initial else { throw Stop.launch }
        for trial in 1...count {
            guard focused(), !taken, observer.marker() == before else { throw Stop.takeover }
            let started = ContinuousClock.now
            let expected = 1 - before
            var markerTime: ContinuousClock.Instant?
            var receipt: RequestTrace?
            desk.onReceipt = { receipt = $0 }
            let witness = Task { @MainActor in
                while !Task.isCancelled, !taken, focused(), ContinuousClock.now < started.advanced(by: .seconds(9)) {
                    if desk.measuring?.phases[.queued] != nil || receipt != nil {
                        let marker = await Task.detached(priority: .userInitiated) { observer.marker() }.value
                        if marker == expected { markerTime = .now; return }
                    }
                    try? await Task.sleep(for: .milliseconds(8))
                }
            }
            defer { witness.cancel(); desk.onReceipt = nil }
            let zero: ContinuousClock.Instant
            var finals = 0
            if let factory {
                let sample = try await SkyDipVoiceMatrix.recognize(voice: "Samantha", phrase: "Switch to the next tab",
                    factory: factory, hold: mode == "held", desk: desk, verifier: verifier)
                zero = sample.lastSample
                finals = sample.transcripts.count
            } else {
                zero = .now
                desk.run("Switch to the next tab")
            }
            let until = zero.advanced(by: .seconds(4))
            while !taken, focused(), ContinuousClock.now < until, markerTime == nil || receipt == nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            witness.cancel()
            let changed = !taken && focused() && observer.marker() == expected
            let verified = receipt?.outcome == .finished && receipt?.steps.count == 1 &&
                receipt?.steps.first?.result == .verified && receipt?.models == 0 && receipt?.reviews == 0
            let ok = changed && markerTime != nil && verified && (mode == "typed" || finals == 1)
            var fields: [String: Any] = [
                "trial": trial, "mode": mode, "state": verified ? "verified" : "unconfirmed",
                "outcome": taken ? "takeover" : ok ? "verified" : !focused() ? "lost_focus" :
                    verified && !changed ? "unwitnessed" : changed ? "unconfirmed" : "timeout",
                "marker": changed, "steps": receipt?.steps.count ?? 0, "models": receipt?.models ?? 0,
                "reviews": receipt?.reviews ?? 0, "finals": finals,
                "wall_ms": RequestTrace.milliseconds(started, .now)
            ]
            if let time = markerTime { fields["effect_ms"] = RequestTrace.milliseconds(zero, time) }
            if let receipt {
                fields["id"] = receipt.id.uuidString
                for (phase, time) in receipt.phases { fields[phase.rawValue + "_ms"] = RequestTrace.milliseconds(zero, time) }
            }
            let data = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
            FileHandle.standardOutput.write(Data("SKYDIP_WITNESS ".utf8) + data + Data([10]))
            guard ok else { throw taken ? Stop.takeover : Stop.noMarker }
            before = expected
        }
    }
}
