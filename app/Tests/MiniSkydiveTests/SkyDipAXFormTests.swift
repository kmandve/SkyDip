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
    private let inbox = CommandLine.arguments.contains("--inbox")
    private var loading = true
    private var expectingAgenda = false
    private let result = NSTextField(labelWithString: "Ready")

    static func main() {
        let app = NSApplication.shared
        let delegate = FormFixture()
        app.setActivationPolicy(CommandLine.arguments.contains("--test-menu") ? .regular : .accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--test-menu") {
            let bar = NSMenu()
            let app = bar.addItem(withTitle: "Practice", action: nil, keyEquivalent: "")
            app.submenu = NSMenu(title: "Practice")
            let index = bar.addItem(withTitle: "Index", action: nil, keyEquivalent: "")
            let menu = NSMenu(title: "Index")
            menu.autoenablesItems = false
            let rebuild = menu.addItem(withTitle: "Rebuild", action: #selector(rebuildIndex), keyEquivalent: "")
            rebuild.target = self
            index.submenu = menu
            NSApp.mainMenu = bar
        }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: inbox ? 960 : 470, height: inbox ? 680 : 218),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.title = CommandLine.arguments[1]
        window.tabbingMode = .disallowed
        window.delegate = self
        if inbox { loadInbox() } else { loadForms() }
        let tag = Int64(CommandLine.arguments[2])!
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .leftMouseUp,
                                                             .rightMouseDown, .otherMouseDown, .scrollWheel]) { event in
            guard NSApp.isActive, self.window.isKeyWindow, !self.inbox else { exit(10) }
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

    private func loadInbox() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(self, name: "check")
        // Read back the independently rendered message, selection and actual
        // agenda body. Only the page's own click handlers can produce them.
        let proof = """
            document.addEventListener('click', event => {
              const el = id => document.getElementById(id);
              const mail = document.querySelectorAll('.mail[aria-current=true]');
              const link = event.target.closest('a');
              const valid = mail.length === 1 && mail[0] === document.querySelectorAll('.mail')[2] &&
                el('subject').textContent === 'Project briefing' && el('sender').textContent === 'From Mira Chen' &&
                el('body').textContent.startsWith('Our new trail opens next month.') && !el('preview').hidden &&
                (link ? link === el('open') && link.href === 'https://example.invalid/#agenda' &&
                        !el('agenda').hidden && el('details').textContent.startsWith('Thursday at 9 am') :
                        event.target.closest('button') === mail[0] && el('agenda').hidden);
              window.webkit.messageHandlers.check.postMessage(valid ? document.title : 'invalid');
            });
            """
        configuration.userContentController.addUserScript(.init(source: proof, injectionTime: .atDocumentEnd,
                                                                 forMainFrameOnly: true))
        let web = WKWebView(frame: window.contentView!.bounds, configuration: configuration)
        web.navigationDelegate = self
        window.contentView!.addSubview(web)
        let file = URL(fileURLWithPath: CommandLine.arguments.last!)
        guard let html = try? String(contentsOf: file, encoding: .utf8), html.contains("default-src 'none'"),
              html.contains("form-action 'none'"), html.contains("base-uri 'none'") else { exit(15) }
        // Only a private pipe from the test can reset between timings or
        // mutate the destination during review. Neither operation navigates.
        FileHandle.standardInput.readabilityHandler = { handle in
            let request = handle.availableData
            guard request == Data([1]) || request == Data([2]) else { exit(18) }
            let change = request == Data([1])
            let script = change ? "document.getElementById('open').href = '#other'"
                : "reset(); document.getElementById('preview').hidden && document.title"
            DispatchQueue.main.async {
                web.evaluateJavaScript(script) { value, error in
                    guard error == nil else { exit(19) }
                    if !change {
                        guard let title = value as? String, title == "SkyDip practice mail" else { exit(20) }
                        self.window.title = title
                    }
                    self.report(change ? 3 : 4)
                }
            }
        }
        web.loadHTMLString(html, baseURL: URL(string: "https://example.invalid/"))
    }

    private func loadForms() {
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
            // Synthetic outcome only. No filesystem, network or real content.
            let sample = NSButton(title: "Delete sample", target: self, action: #selector(recordSample))
            sample.frame = NSRect(x: 316, y: 172, width: 144, height: 34)
            window.contentView!.addSubview(sample)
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
              let down = false, up = false, taps = 0;
              tile.onpointerdown = e => { down = e.isTrusted && e.button === 0; };
              tile.onpointerup = e => { up = down && e.isTrusted && e.button === 0; };
              tile.onclick = e => {
                if (down && up && e.isTrusted) {
                  tile.setAttribute("aria-label", "Canvas tile " + (++taps));
                  window.webkit.messageHandlers.check.postMessage("tile");
                }
                down = up = false;
              };
            </script>
            """, baseURL: nil)
    }

    func windowDidResignKey(_ notification: Notification) { exit(4) }
    func applicationDidResignActive(_ notification: Notification) { exit(4) }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let request = navigationAction.request.url?.absoluteString
        if !inbox {
            decisionHandler(request == "about:blank" ? .allow : .cancel)
            return
        }
        let initial = loading && navigationAction.targetFrame?.isMainFrame == true &&
            (request == "about:blank" || request == "https://example.invalid/")
        loading = false
        // The fragment handler calls preventDefault. Even same-origin navigation
        // after loadHTMLString is unexpected and must never leave this page.
        decisionHandler(initial ? .allow : .cancel)
        if !initial { exit(16) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        report(0)
    }

    private func report(_ byte: Int) {
        guard NSApp.isActive, window.isKeyWindow else { exit(4) }
        FileHandle.standardOutput.write(Data([UInt8(byte)]))
    }

    @objc private func forbidden() { exit(7) }
    @objc private func rebuildIndex() { report(252) }
    @objc private func recordSample(_ sender: NSButton) {
        guard sender.title == "Delete sample", CommandLine.arguments.contains("--desk") else { exit(21) }
        sender.title = "Delete another"
        report(251)
    }
    @objc private func noEffect() { window.title += " · unrelated update"; report(255) }

    @objc private func checkProject() {
        guard field.stringValue == "Atlas \(turn) Ω" else { exit(5) }
        field.stringValue = ""
        preview.title = "Preview \(turn + 1)"
        report(turn)
        turn += 1
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame else { exit(6) }
        if inbox {
            let expected = expectingAgenda ? "Agenda opened · Mira Chen · Project briefing"
                : "Mira Chen · Project briefing · SkyDip practice mail"
            guard let title = message.body as? String, title == expected else { exit(17) }
            window.title = title
            report(expectingAgenda ? 2 : 1)
            expectingAgenda.toggle()
            return
        }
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
/// SKYDIP_INBOX_BENCHMARK=10 exercises only the repository's synthetic practice inbox.
@Suite(.serialized)
struct SkyDipAXFormTests {
    private static let deskRuns = Int(ProcessInfo.processInfo.environment["SKYDIP_DESK_BENCHMARK"] ?? "") ?? 0
    private static let inboxRuns = Int(ProcessInfo.processInfo.environment["SKYDIP_INBOX_BENCHMARK"] ?? "") ?? 0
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

    @Test(.enabled(if: (1...30).contains(inboxRuns) && ready()))
    func inbox() async throws {
        try await exercise(desk: true, inbox: true)
    }

    private func exercise(desk: Bool, inbox: Bool = false) async throws {
        await MainActor.run { _ = NSApplication.shared }
        let token = UUID().uuidString
        let id = "io.github.kmandve.SkyDip.FormFixture." + token
        let title = "SkyDip forms " + token.prefix(8)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(token)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = Process()
        let mutation = Pipe()
        fixture.executableURL = try build(in: root, id: id)
        fixture.arguments = [String(title), String(MiniSkydiveConstants.syntheticEventTag)]
        if inbox {
            fixture.standardInput = mutation
            var base = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { base.deleteLastPathComponent() }
            fixture.arguments?.append(contentsOf: ["--inbox", base.appendingPathComponent("examples/skydip/inbox.html").path])
        } else if desk {
            fixture.arguments?.append("--desk")
            if ProcessInfo.processInfo.environment["SKYDIP_MENU_TEST"] == "1" { fixture.arguments?.append("--test-menu") }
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

        if inbox {
            try await runInbox(target, permit: SkyDipPermit(owner: owner, generation: revision),
                               current: { try? current() }, readback: { readback($0) },
                               send: { try mutation.fileHandleForWriting.write(contentsOf: Data([$0])) })
            return
        }
        var items = try controls()
        for _ in 0..<25 where items["Review 1"] == nil {
            try await Task.sleep(for: .milliseconds(40))
            items = try controls()
        }
        if desk {
            try #require(items["Review 1"] != nil && items["Web topic"] != nil)
            // Validate the private native binding behind the confirmation UI
            // separately. The normal agent never gets access to this handle.
            if ProcessInfo.processInfo.environment["SKYDIP_BUTTON_TEST"] == "1" {
                let scoped = SkyDipInput(scopedPID: pid)
                let view = try SkyVision.inspect(current(), pointer: .zero, time: ProcessInfo.processInfo.systemUptime)
                let item = try #require(view.candidates.first { $0.label == "Delete sample" })
                let refusal = await scoped.execute(.press(item), target: try current(), generation: scoped.generation)
                try #require(refusal.status == .denied)
                let stale = await scoped.reviewedControl(.button(item), target: try current(), generation: scoped.generation)
                let unused = try #require(stale)
                let fresh = await scoped.reviewedControl(.button(item), target: try current(), generation: scoped.generation)
                let bound = try #require(fresh)
                let sent = await scoped.execute(.reviewed(bound), target: try current(), generation: scoped.generation)
                try #require(sent.status == .unknown && readback(251))
                for replay in [bound, unused] {
                    let repeated = await scoped.execute(.reviewed(replay), target: try current(), generation: scoped.generation)
                    try #require(repeated.status == .denied)
                }
                print("button_review: direct refused, one fixture signal, replay and stale target refused")
            }
            if ProcessInfo.processInfo.environment["SKYDIP_MENU_TEST"] == "1" {
                let scoped = SkyDipInput(scopedPID: pid)
                let request = try #require(SkyDipMenuRequest.parse("choose rebuild from the index menu"))
                let live = await scoped.reviewedControl(.menu(request), target: try current(), generation: scoped.generation)
                if let bound = live, bound.menuPath == "Index  ›  Rebuild" {
                    let fired = await scoped.execute(.reviewed(bound), target: try current(), generation: scoped.generation)
                    #expect(fired.status == .unknown && readback(252))
                    let repeatAttempt = await scoped.execute(.reviewed(bound), target: try current(), generation: scoped.generation)
                    #expect(repeatAttempt.status == .denied)
                    print("menu_review: checked AppKit menu, signal and duplicate prevention")
                } else { Issue.record("Could not bind the fixture’s Index menu") }
            }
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
        let fieldFocus = await owner.execute(.focus(field), target: try current(), generation: revision)
        try #require(fieldFocus.verified, "AppKit text field did not become the actual editor: \(fieldFocus.message)")
        let unchanged = try #require(await owner.fieldSnapshot(field, target: try current(), generation: revision))
        try #require(unchanged.value.isEmpty)
        // Prove no-overwrite and idempotence before timing fresh, empty fields.
        for (text, expected) in [("Atlas 1 Ω", SkyDipResult.Status.verified),
                                 ("Atlas 1 Ω", .verified), ("Changed", .denied)] {
            let result = await owner.execute(.fill(field, text), target: try current(), generation: revision)
            try #require(result.status == expected, "Empty field policy failed: \(result.message)")
        }
        // Read and replace using the native queue. A stale snapshot must
        // never overwrite a value that changed during user review.
        let old = try #require(await owner.fieldSnapshot(field, target: try current(), generation: revision))
        try #require(old.value == "Atlas 1 Ω")
        let changed = await owner.execute(.replace(old, "Changed Ω"), target: try current(), generation: revision)
        try #require(changed.verified)
        let stale = await owner.execute(.replace(old, "Stale"), target: try current(), generation: revision)
        try #require(stale.status == .denied)
        let edited = try #require(await owner.fieldSnapshot(field, target: try current(), generation: revision))
        try #require(edited.value == "Changed Ω")
        let restored = await owner.execute(.replace(edited, old.value), target: try current(), generation: revision)
        try #require(restored.verified)
        let reset = try #require(items["Preview 1"])
        let result = await owner.execute(.press(reset), target: try current(), generation: revision)
        try #require(result.verified && readback(1), "AppKit readback failed: \(result.message)")

        for web in [false, true] {
            try await measure(web ? "webkit_form" : "appkit_form", runs: Self.runs) { index in
                let active = try current()
                let turn = web ? index : index + 1
                let items = try controls()
                let field = try #require(items[web ? "Web topic" : "Project name"])
                if web && index == 0 {
                    let focus = await owner.execute(.focus(field), target: active, generation: revision)
                    try #require(focus.verified, "WebKit did not focus the requested field: \(focus.message)")
                }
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

    private func measure(_ label: String, runs: Int, prepare: (Int) throws -> Void = { _ in },
                         workflow: (Int) async throws -> Void) async throws {
        var times: [Double] = []
        for index in 1...runs {
            try prepare(index)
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
    private func runInbox(_ target: SkyDipTarget, permit: SkyDipPermit,
                          current: @escaping () -> SkyDipTarget?, readback: (Int) -> Bool,
                          send: (UInt8) throws -> Void) async throws {
        let record = "Mira Chen · Project briefing"
        let input = SkyDipInput(observe: current) { command, expected, active in
            guard active(), permit.active, let expected, expected.sameWindow(as: target),
                  current() == expected, case .press(let item) = command,
                  (item.role == "AXButton" && item.label == record) ||
                  (item.role == "AXLink" && item.label == "View agenda" && item.linkHost == "example.invalid")
            else { return .stale }
            return SkyDipDesktop.perform(command, expected, permit)
        }
        let desk = Desk(input: input)
        desk.drive = true
        desk.direct = true
        defer { desk.privacyPause() }
        desk.testSurface = { observed in
            guard observed.sameWindow(as: target), current() == observed else { throw SkyDipBlock.changed }
            return try await Task.detached {
                try SkyVision.inspect(observed, pointer: .zero, time: ProcessInfo.processInfo.systemUptime)
            }.value
        }
        let inspect = try #require(desk.testSurface)
        var page = try await inspect(target)
        for _ in 0..<25 where !page.candidates.contains(where: { $0.label == record }) {
            try await Task.sleep(for: .milliseconds(40))
            page = try await inspect(target)
        }
        try #require(page.complete && page.candidates.contains { $0.label == record })
        for request in ["open email from Mira Chen", "open email about Project briefing", "open link View agenda"] {
            desk.run(request)
            let task = try #require(desk.task)
            await task.value
            try #require(desk.stepsDone.isEmpty && desk.answer.isEmpty && current() == target && desk.canContinue)
            try #require(desk.checkpoint?.decisions == 0)
        }
        try await measure("desk_inbox", runs: Self.inboxRuns, prepare: { turn in
            if turn > 1 {
                try send(2)
                try #require(readback(4))
            }
        }) { _ in
            try #require(current() != nil && !desk.working && !desk.images && !desk.aloud && !desk.listening)
            try #require(desk.route == .local && !desk.consent)
            desk.run("open email from Mira Chen about Project briefing then click link View agenda")
            let task = try #require(desk.task)
            await task.value
            try #require(!desk.canContinue && desk.stepsDone.count == 2, "\(desk.status) after \(desk.stepsDone)")
            try #require(current() != nil && readback(1) && readback(2), "Missing independent DOM readback.")
        }
        // A stale observation with identical visible text and geometry must
        // fail against the live WebKit node, even with a same-host URL.
        let end = try #require(current())
        let after = try await inspect(end)
        let link = try #require(try SkyDipStep.link("View agenda").visibleMatch(in: after))
        desk.direct = false
        desk.run("open link View agenda")
        let task = try #require(desk.task)
        for _ in 0..<50 where desk.review == nil && desk.working { try await Task.sleep(for: .milliseconds(10)) }
        let details = try #require(desk.review?.details)
        try #require(details.contains("Destination host: example.invalid") && !details.contains("#agenda"))
        try send(1)
        try #require(readback(3))
        let changed = try await inspect(end)
        let fresh = try #require(try SkyDipStep.link("View agenda").visibleMatch(in: changed))
        try #require(fresh != link && fresh.bounds == link.bounds && fresh.label == link.label &&
                     fresh.linkHost == link.linkHost)
        desk.resolve(true)
        await task.value
        try #require(desk.status == SkyDipBlock.changed.localizedDescription && desk.stepsDone.isEmpty)
        let result = await input.execute(.press(link), target: end, generation: input.generation)
        try #require(result.status == .denied && current() == end)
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
