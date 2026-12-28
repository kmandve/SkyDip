import AppKit
import ApplicationServices

#if SKYDIP_GESTURE_FIXTURE
/// This independent app consumes test events locally. It never opens a menu,
/// changes documents, accesses the network, or forwards clicks to another app.
@main
@MainActor
final class GestureFixture: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!
    private var monitor: Any?
    private var phase = 0
    private var lastX: CGFloat = 100
    private var moves = 0

    static func main() {
        let app = NSApplication.shared
        let fixture = GestureFixture()
        app.setActivationPolicy(.accessory)
        app.delegate = fixture
        withExtendedLifetime(fixture) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 180), styleMask: [.titled],
                          backing: .buffered, defer: false)
        window.title = CommandLine.arguments[1]
        window.tabbingMode = .disallowed
        window.delegate = self
        window.acceptsMouseMovedEvents = true
        let tile = NSButton(title: "Practice tile", target: nil, action: nil)
        tile.bezelStyle = .regularSquare
        tile.frame = NSRect(x: 20, y: 55, width: 360, height: 70)
        window.contentView!.addSubview(tile)
        let tag = Int64(CommandLine.arguments[2])!
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .mouseMoved, .leftMouseDown,
            .leftMouseUp, .rightMouseDown, .rightMouseUp, .leftMouseDragged, .otherMouseDown, .scrollWheel]) { event in
            if event.cgEvent?.getIntegerValueField(.eventSourceUserData) != tag {
                if event.type == .mouseMoved { return event }
                exit(10)
            }
            guard NSApp.isActive, self.window.isKeyWindow, event.window === self.window,
                  event.modifierFlags.intersection([.command, .control, .shift, .option]).isEmpty else { exit(11) }
            self.consume(event)
            return nil
        }
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { exit(3) }
        report(0)
    }

    func windowDidResignKey(_ notification: Notification) { exit(4) }
    func applicationDidResignActive(_ notification: Notification) { exit(4) }

    private func report(_ value: UInt8) {
        FileHandle.standardOutput.write(Data([value]))
    }

    private func consume(_ event: NSEvent) {
        let p = event.locationInWindow
        guard abs(p.y - 90) < 1, phase >= 8 || abs(p.x - 100) < 1 else { exit(12) }
        switch (phase, event.type) {
        case (0, .mouseMoved): report(1)
        case (1, .rightMouseDown) where event.buttonNumber == 1: break
        case (2, .rightMouseUp) where event.buttonNumber == 1: report(2)
        case (3, .leftMouseDown) where event.clickCount == 1: break
        case (4, .leftMouseUp): break
        case (5, .leftMouseDown) where event.clickCount == 2: break
        case (6, .leftMouseUp): report(3)
        case (7, .leftMouseDown): break
        case (8, .leftMouseDragged) where p.x > lastX && p.x <= 300:
            moves += 1
            lastX = p.x
            return
        case (8, .leftMouseUp) where moves >= 2 && abs(p.x - 300) < 1 && abs(lastX - 300) < 1:
            report(4)
        default: exit(13)
        }
        phase += 1
    }
}
#else
import Testing
@testable import MiniSkydiveKit

/// SKYDIP_GESTURE_TEST=1 swift test -c release --filter SkyDipAXGestureTests
/// Takes focus briefly, only with a ready session and existing grants.
@Suite(.serialized)
struct SkyDipAXGestureTests {
    private static func ready() -> Bool {
        guard let state = CGSessionCopyCurrentDictionary() as? [String: Any],
              state[kCGSessionOnConsoleKey as String] as? Bool == true,
              state[kCGSessionLoginDoneKey as String] as? Bool == true,
              state["CGSSessionScreenIsLocked"] as? Bool != true,
              CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return false }
        return AXIsProcessTrusted() && CGPreflightPostEventAccess()
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKYDIP_GESTURE_TEST"] == "1" && ready()))
    func independentPointerReadback() async throws {
        await MainActor.run { _ = NSApplication.shared }
        let token = UUID().uuidString
        let title = "SkyDip gestures " + token.prefix(8)
        let id = "io.github.kmandve.SkyDip.GestureFixture." + token
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(token)
        defer { try? FileManager.default.removeItem(at: root) }
        let contents = root.appendingPathComponent("SkyDipGestureTest.app/Contents")
        let bin = contents.appendingPathComponent("MacOS")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let executable = bin.appendingPathComponent("GestureFixture")
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "GestureFixture",
                                   "CFBundlePackageType": "APPL", "LSUIElement": true]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-parse-as-library", "-D", "SKYDIP_GESTURE_FIXTURE",
                              #filePath, "-o", executable.path]
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)

        let fixture = Process(), events = Pipe(), gate = SkyDipInput()
        fixture.executableURL = executable
        fixture.arguments = [String(title), String(MiniSkydiveConstants.syntheticEventTag)]
        fixture.standardOutput = events
        fixture.terminationHandler = { _ in gate.cancel() }
        try #require(Self.ready())
        try fixture.run()
        defer {
            gate.cancel()
            if fixture.isRunning { fixture.terminate() }
            fixture.waitUntilExit()
        }
        let pid = fixture.processIdentifier
        func readback(_ value: UInt8) -> Bool {
            let reader = events.fileHandleForReading
            var fd = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&fd, 1, 1800) == 1 else { return false }
            return (try? reader.read(upToCount: 1)) == Data([value])
        }
        try #require(readback(0))
        var active: SkyDipTarget?
        for _ in 0..<30 {
            if let target = SkyDipDesktop.target(matching: pid) { active = target; break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let target = try #require(active)
        try #require(target.pid == pid && target.bundleID == id && target.windowTitle == title)
        let y = target.bounds.height - 90
        let p = CGPoint(x: 100, y: y)
        let actions: [SkyDipGesture] = [.hover(p), .rightClick(p), .doubleClick(p), .drag(p, CGPoint(x: 300, y: y))]
        for (index, gesture) in actions.enumerated() {
            try #require(Self.ready() && fixture.isRunning && SkyDipDesktop.target(matching: pid) == target)
            let outcome = await gate.execute(.gesture(gesture), target: target, generation: 0)
            try #require(outcome.status == .unknown, "Unexpected result for \(gesture.detail): \(outcome.message)")
            try #require(readback(UInt8(index + 1)), "Missing independent event for \(gesture.detail)")
        }
    }
}
#endif
