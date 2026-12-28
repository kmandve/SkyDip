import AppKit
import ApplicationServices

#if SKYDIP_FORM_FIXTURE
import WebKit

/// Compiled into an independent, ephemeral test application. No browser profile,
/// remote navigation, disk-backed website data or access to another window.
@main
@MainActor
final class FormFixture: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    private var window: NSWindow!
    private let field = NSTextField(frame: NSRect(x: 16, y: 136, width: 216, height: 25))
    private let preview = NSButton(title: "Preview 1", target: nil, action: nil)
    private var turn = 1
    private var webTurn = 1
    private var taps = 0
    private var monitor: Any?
    private let result = NSTextField(labelWithString: "Ready")

    static func main() {
        let app = NSApplication.shared
        let delegate = FormFixture()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 470, height: 218),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.title = CommandLine.arguments[1]
        window.tabbingMode = .disallowed
        window.delegate = self
        field.setAccessibilityLabel("Project name")
        window.contentView!.addSubview(field)
        preview.frame = NSRect(x: 236, y: 130, width: 122, height: 34)
        preview.target = self
        preview.action = #selector(checkProject)
        window.contentView!.addSubview(preview)
        if CommandLine.arguments.contains("--desk") {
            // SkyVision correctly refuses any window containing a secure input.
            result.frame = NSRect(x: 16, y: 177, width: 300, height: 25)
            window.contentView!.addSubview(result)
        } else {
            let inert = NSButton(title: "Inspect", target: self, action: #selector(noEffect))
            inert.frame = NSRect(x: 360, y: 130, width: 95, height: 34)
            window.contentView!.addSubview(inert)

            let secret = NSSecureTextField(frame: NSRect(x: 16, y: 177, width: 216, height: 25))
            secret.setAccessibilityLabel("Project code")
            window.contentView!.addSubview(secret)
            let dangerous = NSButton(title: "Send", target: self, action: #selector(forbidden))
            dangerous.frame = NSRect(x: 236, y: 172, width: 122, height: 34)
            window.contentView!.addSubview(dangerous)
        }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(self, name: "check")
        let web = WKWebView(frame: NSRect(x: 10, y: 6, width: 450, height: 114), configuration: configuration)
        web.navigationDelegate = self
        window.contentView!.addSubview(web)
        web.loadHTMLString("""
            <!doctype html><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; form-action 'none'; base-uri 'none'">
            <style>body {font: 14px system-ui} input,button {height: 32px;width: 155px}</style>
            <label for="topic">Web topic</label>
            <input id="topic" type="text" autocomplete="off">
            <button type="button" id="review">Review 1</button>
            <canvas id="tile" aria-label="Canvas tile" width="160" height="32"
                    style="position:absolute;left:140px;top:66px;background:#467cd8"></canvas>
            <script>
              const field = document.getElementById("topic"), button = document.getElementById("review");
              let turn = 1;
              button.onclick = () => {
                const value = field.value;
                field.value = "";
                button.textContent = "Review " + (++turn);
                window.webkit.messageHandlers.check.postMessage(value);
              };
              const tile = document.getElementById("tile");
              let down = false, up = false;
              tile.onpointerdown = e => { down = e.isTrusted && e.button === 0; };
              tile.onpointerup = e => { up = down && e.isTrusted && e.button === 0; };
              tile.onclick = e => {
                if (down && up && e.isTrusted) window.webkit.messageHandlers.check.postMessage("tile");
                down = up = false;
              };
            </script>
            """, baseURL: nil)
        let tag = Int64(CommandLine.arguments[2])!
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .leftMouseUp,
                                                             .rightMouseDown, .otherMouseDown, .scrollWheel]) { event in
            guard NSApp.isActive, self.window.isKeyWindow else { exit(10) }
            guard event.type == .leftMouseDown || event.type == .leftMouseUp else { exit(11) }
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) == tag else { exit(12) }
            guard event.window === self.window else { exit(13) }
            guard abs(event.locationInWindow.x - 230) < 1,
                  abs(event.locationInWindow.y - 38) < 1 else { exit(14) }
            return event
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 14) { exit(3) }
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
    }

    func windowDidResignKey(_ notification: Notification) { exit(4) }
    func applicationDidResignActive(_ notification: Notification) { exit(4) }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        report(0)
    }

    private func report(_ byte: Int) {
        guard NSApp.isActive, window.isKeyWindow else { exit(4) }
        FileHandle.standardOutput.write(Data([UInt8(byte)]))
    }

    @objc private func forbidden() { exit(7) }
    @objc private func noEffect() { report(255) }

    @objc private func checkProject() {
        guard field.stringValue == "Atlas \(turn) Ω" else { exit(5) }
        field.stringValue = ""
        preview.title = "Preview \(turn + 1)"
        report(turn)
        turn += 1
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame else { exit(6) }
        if message.body as? String == "tile" {
            taps += 1
            window.title = CommandLine.arguments[1] + " · \(taps)"
            report(200 + taps)
            return
        }
        let modelTurn = CommandLine.arguments.contains("--model-turn-\(webTurn)")
        guard message.body as? String == (modelTurn ? "Oslo" : "Birch \(webTurn) β") else { exit(6) }
        if modelTurn { result.stringValue = "Oslo results" }
        report(100 + webTurn)
        webTurn += 1
    }
}
#else
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

/// Opt in with SKYDIP_AX_FORM_BENCHMARK=10 swift test -c release --filter SkyDipAXFormTests.
/// Brings one short-lived synthetic helper to the front. Never requests permission.
/// Set SKYDIP_DESK_BENCHMARK=10 to include typed task routing and live AX observation.
/// Add SKYDIP_DESK_MODEL_TEST=1 for an on-device goal against the same offline page.
@Suite(.serialized)
struct SkyDipAXFormTests {
    private static let deskRuns = Int(ProcessInfo.processInfo.environment["SKYDIP_DESK_BENCHMARK"] ?? "") ?? 0
    private static let model = ProcessInfo.processInfo.environment["SKYDIP_DESK_MODEL_TEST"] == "1"
    private static let runs = Int(ProcessInfo.processInfo.environment["SKYDIP_AX_FORM_BENCHMARK"] ?? "") ?? 0

    private static func ready() -> Bool {
        guard let state = CGSessionCopyCurrentDictionary() as? [String: Any],
              state[kCGSessionOnConsoleKey as String] as? Bool == true,
              state[kCGSessionLoginDoneKey as String] as? Bool == true,
              state["CGSSessionScreenIsLocked"] as? Bool != true,
              CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return false }
        return AXIsProcessTrusted() && CGPreflightPostEventAccess()
    }

    private func build(in root: URL, id: String) throws -> URL {
        let contents = root.appendingPathComponent("SkyDipFormTest.app/Contents")
        let bin = contents.appendingPathComponent("MacOS")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let executable = bin.appendingPathComponent("FormFixture")
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "FormFixture",
                                   "CFBundlePackageType": "APPL", "LSUIElement": true]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-parse-as-library", "-D", "SKYDIP_FORM_FIXTURE", #filePath, "-o", executable.path]
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)
        return executable
    }

    @Test(.enabled(if: (1...30).contains(runs) && ready()))
    func confirmedForms() async throws {
        try await exercise(desk: false)
    }

    @Test(.enabled(if: (1...30).contains(deskRuns) && ready()))
    func deskWorkflows() async throws {
        try await exercise(desk: true)
    }

    private func exercise(desk: Bool) async throws {
        await MainActor.run { _ = NSApplication.shared }
        let token = UUID().uuidString
        let id = "io.github.kmandve.SkyDip.FormFixture." + token
        let title = "SkyDip forms " + token.prefix(8)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(token)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = Process()
        fixture.executableURL = try build(in: root, id: id)
        fixture.arguments = [String(title), String(MiniSkydiveConstants.syntheticEventTag)]
        if desk {
            fixture.arguments?.append("--desk")
            if Self.model { fixture.arguments?.append("--model-turn-\(Self.deskRuns + 1)") }
        }
        let pipe = Pipe()
        fixture.standardOutput = pipe
        let owner = SkyDipInput()
        fixture.terminationHandler = { _ in owner.cancel() }
        try #require(Self.ready())
        try fixture.run()
        defer {
            owner.cancel()
            if fixture.isRunning { fixture.terminate() }
            fixture.waitUntilExit()
        }
        let pid = fixture.processIdentifier
        func readback(_ index: Int, timeout: Int32 = 300) -> Bool {
            let reader = pipe.fileHandleForReading
            var fd = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
            return poll(&fd, 1, timeout) == 1 && (try? reader.read(upToCount: 1)) == Data([UInt8(index)])
        }
        func focused() -> Bool {
            fixture.isRunning && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        }
        try #require(readback(0, timeout: 3500), "The offline test page did not become ready.")
        try #require(focused())
        // The navigation delegate can finish before AXFocusedWindow appears.
        var initial = SkyDipDesktop.target(matching: pid)
        for _ in 0..<20 where initial == nil {
            try await Task.sleep(for: .milliseconds(25))
            try #require(focused())
            initial = SkyDipDesktop.target(matching: pid)
        }
        let target = try #require(initial)
        try #require(target.bundleID == id && target.pid == pid && target.windowTitle == title)
        let window = try #require(target.window)
        let revision = owner.generation

        func current() throws -> SkyDipTarget {
            try #require(Self.ready() && focused() && owner.generation == revision)
            let active = try #require(SkyDipDesktop.target(matching: pid))
            try #require(active.sameWindow(as: target))
            return active
        }

        // An initially empty WKWebView AXGroup can populate asynchronously
        // after the first AX traversal. Never traverse beyond this one helper.
        func controls() throws -> [String: SkyDipCandidate] {
            var nodes = [window]
            var items: [String: SkyDipCandidate] = [:]
            var index = 0
            while index < nodes.count && index < 50 {
                let node = nodes[index]
                index += 1
                try #require(focused() && AX.inWindow(node, target))
                let a = AX.attributes(node, ["AXRole", "AXPosition", "AXSize", "AXChildren"])
                if let children = a["AXChildren"] as? [AXUIElement] { nodes.append(contentsOf: children.prefix(50)) }
                var position = CGPoint.zero, size = CGSize.zero
                guard let role = a["AXRole"] as? String, ["AXButton", "AXTextField"].contains(role),
                      let name = SkyDipInput.controlLabel(node),
                      AX.read(a["AXPosition"], type: .cgPoint, into: &position),
                      AX.read(a["AXSize"], type: .cgSize, into: &size) else { continue }
                try #require(items[name] == nil)
                items[name] = SkyDipCandidate(label: name, role: role, bounds: CGRect(origin: position, size: size))
            }
            return items
        }

        var items = try controls()
        for _ in 0..<25 where items["Review 1"] == nil {
            try await Task.sleep(for: .milliseconds(40))
            items = try controls()
        }
        if desk {
            try #require(items["Review 1"] != nil && items["Web topic"] != nil)
            try await runDesk(target, permit: SkyDipPermit(owner: owner, generation: revision),
                              current: { try? current() }, readback: { readback($0) })
            return
        }
        // An innocuous caller hint cannot override a dangerous live control.
        try #require(items["Project code"] == nil && items["Send"] == nil)
        for dx in [120.0, 295.0] {
            let point = CGPoint(x: target.bounds.minX + dx, y: target.bounds.maxY - 189)
            let result = await owner.execute(.tap(point, "Here"), target: try current(), generation: revision)
            try #require(result.status == .denied)
        }
        let field = try #require(items["Project name"])
        let inert = try #require(items["Inspect"])
        let attempt = UUID()
        for _ in 0..<2 {
            let result = await owner.execute(.press(inert), target: try current(), generation: revision, id: attempt)
            try #require(result.status == .unknown, "An inert button was reported as successful: \(result.message)")
        }
        try #require(readback(255))
        for invalid in [SkyDipCandidate(label: "Stale", role: field.role, bounds: field.bounds),
                        SkyDipCandidate(label: field.label, role: "AXTextArea", bounds: field.bounds),
                        SkyDipCandidate(label: field.label, role: field.role, bounds: field.bounds.offsetBy(dx: 1, dy: 0))] {
            let result = await owner.execute(.fill(invalid, "Incorrect"), target: try current(), generation: revision)
            try #require(result.status == .denied)
        }
        // Prove no-overwrite and idempotence before timing fresh, empty fields.
        for (text, expected) in [("Atlas 1 Ω", SkyDipResult.Status.verified),
                                 ("Atlas 1 Ω", .verified), ("Changed", .denied)] {
            let result = await owner.execute(.fill(field, text), target: try current(), generation: revision)
            try #require(result.status == expected, "Empty field policy failed: \(result.message)")
        }
        let reset = try #require(items["Preview 1"])
        let result = await owner.execute(.press(reset), target: try current(), generation: revision)
        try #require(result.verified && readback(1), "AppKit readback failed: \(result.message)")

        for web in [false, true] {
            try await measure(web ? "webkit_form" : "appkit_form", runs: Self.runs) { index in
                let active = try current()
                let turn = web ? index : index + 1
                let items = try controls()
                let field = try #require(items[web ? "Web topic" : "Project name"])
                let button = try #require(items[web ? "Review \(turn)" : "Preview \(turn)"])
                let value = web ? "Birch \(turn) β" : "Atlas \(turn) Ω"
                let filled = await owner.execute(.fill(field, value), target: active, generation: revision)
                try #require(filled.verified, "Fill \(turn) failed: \(filled.message)")
                let pressed = await owner.execute(.press(button), target: try current(), generation: revision)
                try #require(pressed.verified, "Press \(turn) failed: \(pressed.message)")
                try #require(readback((web ? 100 : 0) + turn), "The helper did not read the exact field value.")
            }
        }

        try await measure("webkit_canvas", runs: Self.runs) { index in
            let active = try current()
            // A synthetic tile at a known offset inside this exact helper.
            let point = CGPoint(x: active.bounds.minX + 230, y: active.bounds.maxY - 38)
            let tapped = await owner.execute(.tap(point, "Canvas tile"), target: active, generation: revision)
            try #require(readback(200 + index), "Missing trusted canvas down/up/click: \(tapped.message)")
            try #require(tapped.verified)
            let after = try current()
            try #require(after.windowTitle == title + " · \(index)")
        }
    }

    private func measure(_ label: String, runs: Int, workflow: (Int) async throws -> Void) async throws {
        var times: [Double] = []
        for index in 1...runs {
            let start = DispatchTime.now().uptimeNanoseconds
            try await workflow(index)
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        let sorted = times.sorted()
        let median = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
        let p95 = sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1]
        print("\(label) n=\(sorted.count) median_ms=\(median) p95_ms=\(p95) failures=0 samples_ms=\(times)")
    }

    @MainActor
    private func runDesk(_ target: SkyDipTarget, permit: SkyDipPermit,
                         current: @escaping () -> SkyDipTarget?, readback: (Int) -> Bool) async throws {
        let tile = CGPoint(x: target.bounds.minX + 230, y: target.bounds.maxY - 38)
        // Both input hooks are bound to the helper PID, AX window and initial
        // bounds. Even an unexpected model proposal cannot dispatch a shortcut,
        // launch, scroll, or point to a different part of the window.
        let input = SkyDipInput(observe: current) { command, expected, active in
            guard active(), permit.active, let expected, expected.sameWindow(as: target),
                  current() == expected else { return .stale }
            switch command {
            case .fill(let field, _) where ["Project name", "Web topic"].contains(field.label): break
            case .press(let button) where button.label.hasPrefix("Preview ") || button.label.hasPrefix("Review "): break
            case .tap(let point, "Here") where point == tile: break
            default: return .unavailable
            }
            return SkyDipDesktop.perform(command, expected, permit)
        }
        let desk = Desk(input: input)
        desk.drive = true
        desk.direct = true
        desk.testSurface = { observed in
            guard observed.sameWindow(as: target), current() == observed else { throw SkyDipBlock.changed }
            // Live AX only. Do not sample the user's pointer, images or any other window.
            return try await Task.detached {
                try SkyVision.inspect(observed, pointer: .zero, time: ProcessInfo.processInfo.systemUptime)
            }.value
        }
        defer { desk.privacyPause() }
        func submit(_ text: String, steps: Int, signal: Int) async throws {
            try #require(current() != nil && !desk.working && !desk.images && !desk.aloud && !desk.listening)
            try #require(desk.route == .local && !desk.consent)
            desk.run(text)
            let job = try #require(desk.task)
            await job.value
            try #require(!desk.working && !desk.canContinue && desk.stepsDone.count == steps,
                         "\(desk.status) after \(desk.stepsDone)")
            try #require(current() != nil && readback(signal), "Independent helper readback failed.")
        }

        for web in [false, true] {
            try await measure(web ? "desk_webkit" : "desk_appkit", runs: Self.deskRuns) { turn in
                let action = web ? "Review" : "Preview"
                let request = web ? "Fill Web topic with Birch \(turn) β" : "Fill Project name with Atlas \(turn) Ω"
                try await submit("\(request) then press \(action) \(turn) then wait for \(action) \(turn + 1)",
                                 steps: 3, signal: (web ? 100 : 0) + turn)
            }
        }
        try await measure("desk_canvas", runs: Self.deskRuns) { index in
            try await submit("Click at 230, \(Int(target.bounds.height) - 38)", steps: 1, signal: 200 + index)
            try #require(current()?.windowTitle == target.windowTitle + " · \(index)")
        }
        if Self.model {
            let turn = Self.deskRuns + 1
            let start = ContinuousClock.now
            try await submit("Task Fill Web topic with Oslo, then press Review \(turn). When Oslo results is visible answer with Oslo.",
                             steps: 2, signal: 100 + turn)
            try #require(desk.answer.localizedCaseInsensitiveContains("Oslo") && desk.status.hasPrefix("Model response"))
            print("desk_local_goal verified two effects and the resulting answer in \(start.duration(to: .now))")
        }
    }
}
#endif
