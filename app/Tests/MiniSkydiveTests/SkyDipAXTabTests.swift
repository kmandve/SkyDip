import AppKit
import ApplicationServices
import Carbon.HIToolbox

#if SKYDIP_TAB_FIXTURE
// Compiled separately into a disposable, uniquely identified test application.
@main
@MainActor
final class TabFixture: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let tabs = NSTabView(frame: NSRect(x: 0, y: 0, width: 320, height: 125))
    private var window: NSWindow!
    private var monitor: Any?

    static func main() {
        let app = NSApplication.shared
        let delegate = TabFixture()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: tabs.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.title = CommandLine.arguments[1]
        window.delegate = self
        window.tabbingMode = .disallowed
        for label in ["One", "Two", "Three"] {
            let item = NSTabViewItem(identifier: label)
            item.label = label
            item.view = NSTextField(labelWithString: "Synthetic tab " + label)
            tabs.addTabViewItem(item)
        }
        window.contentView = tabs
        tabs.selectTabViewItem(at: 0)
        window.center()
        let tag = Int64(CommandLine.arguments[2])!
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [self] event in
            guard NSApp.isActive, window.isKeyWindow, event.type == .keyDown,
                  event.cgEvent?.getIntegerValueField(.eventSourceUserData) == tag,
                  event.keyCode == kVK_Tab, event.modifierFlags.contains(.control) else { exit(2) }
            tabs.selectTabViewItem(at: (tabs.indexOfTabViewItem(tabs.selectedTabViewItem!) + 1) % 3)
            reportSelection()
            return nil
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { exit(3) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) { reportSelection() }
    func windowDidResignKey(_ notification: Notification) { exit(4) }
    func applicationDidResignActive(_ notification: Notification) { exit(4) }

    private func reportSelection() {
        let index = tabs.indexOfTabViewItem(tabs.selectedTabViewItem!)
        FileHandle.standardOutput.write(Data([UInt8(index)]))
    }
}
#else
import Testing
@testable import MiniSkydiveKit

/// Opt in with SKYDIP_AX_TAB_BENCHMARK=30 swift test --filter SkyDipAXTabTests.
/// Briefly brings a temporary window to the front. No permission requests or
/// global posts. Directly exercises the native implementation below the allowlist.
struct SkyDipAXTabTests {
    private static let runs = Int(ProcessInfo.processInfo.environment["SKYDIP_AX_TAB_BENCHMARK"] ?? "") ?? 0

    private static func ready() -> Bool {
        guard let state = CGSessionCopyCurrentDictionary() as? [String: Any],
              state[kCGSessionOnConsoleKey as String] as? Bool == true,
              state[kCGSessionLoginDoneKey as String] as? Bool == true,
              state["CGSSessionScreenIsLocked"] as? Bool != true,
              CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return false }
        return AXIsProcessTrusted() && CGPreflightPostEventAccess()
    }

    private func build(in root: URL, id: String) throws -> URL {
        let contents = root.appendingPathComponent("SkyDipTabTest.app/Contents")
        let bin = contents.appendingPathComponent("MacOS")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let executable = bin.appendingPathComponent("TabFixture")
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "TabFixture",
                                   "CFBundlePackageType": "APPL", "LSUIElement": true]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-parse-as-library", "-D", "SKYDIP_TAB_FIXTURE", #filePath, "-o", executable.path]
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)
        return executable
    }

    @Test(.enabled(if: (1...30).contains(runs) && ready()))
    func controlTab() throws {
        let token = UUID().uuidString
        let id = "io.github.kmandve.SkyDip.TabFixture." + token
        let title = "SkyDip test " + token.prefix(8)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(token)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = Process()
        fixture.executableURL = try build(in: root, id: id)
        fixture.arguments = [String(title), String(MiniSkydiveConstants.syntheticEventTag)]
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
        func readback(_ index: Int, timeout: Int32 = 100) -> Bool {
            let reader = pipe.fileHandleForReading
            var fd = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
            return poll(&fd, 1, timeout) == 1 && (try? reader.read(upToCount: 1)) == Data([UInt8(index)])
        }
        func focused() -> Bool {
            fixture.isRunning && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        }
        try #require(readback(0, timeout: 2500), "The disposable fixture did not become key.")
        try #require(focused())
        let target = try #require(SkyDipDesktop.target(matching: pid))
        try #require(target.bundleID == id && target.pid == pid && target.windowTitle == title)
        let permit = SkyDipPermit(owner: owner, generation: owner.generation)
        var times = [Double]()
        for i in 0..<(Self.runs + 3) {
            try #require(Self.ready() && focused() && permit.active)
            try #require(SkyDipDesktop.target(matching: pid) == target)
            let start = DispatchTime.now().uptimeNanoseconds
            let result = SkyDipDesktop.perform(.nextTab, target, permit)
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            try #require(focused() && permit.active)
            try #require(readback((i + 1) % 3), "The native tab selection did not change exactly once.")
            try #require(result.verified, "AX verification failed on trial \(i): \(result.message)")
            if i >= 3 { times.append(elapsed) }
        }
        let sorted = times.sorted()
        let median = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
        let p95 = sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1]
        print("pid_targeted_control_tab_to_ax_verified n=\(sorted.count) warmups=3 median_ms=\(median) p95_ms=\(p95) samples_ms=\(times)")
        for choice in [SkyDipTabChoice.position(1), .title("two"), .last] {
            try #require(Self.ready() && focused() && permit.active)
            let selected = SkyDipDesktop.perform(.selectTab(choice), target, permit)
            try #require(selected.verified, "Could not select \(choice) in native tab fixture: \(selected.message)")
        }
    }
}
#endif
