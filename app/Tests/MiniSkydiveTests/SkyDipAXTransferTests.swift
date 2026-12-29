import AppKit
import ApplicationServices

#if SKYDIP_TRANSFER_FIXTURE
/// The destination is never given the expected result. Readback comes from its
/// actual NSTextField over a private pipe, independent of Accessibility.
@main
@MainActor
final class TransferFixture: NSObject, NSApplicationDelegate {
    private let field = NSTextField(frame: NSRect(x: 16, y: 24, width: 336, height: 26))
    private var window: NSWindow!
    private var sibling: NSWindow?
    private var monitor: Any?

    static func main() {
        let app = NSApplication.shared
        let delegate = TransferFixture()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 368, height: 80),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.title = args[1]
        window.tabbingMode = .disallowed
        field.setAccessibilityLabel(args[1])
        field.stringValue = args[2]
        window.contentView!.addSubview(field)
        // A field transfer must never send keystrokes or mouse events.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { _ in exit(2) }
        FileHandle.standardInput.readabilityHandler = { handle in
            let command = handle.availableData
            guard command.count == 1, let byte = command.first else { exit(3) }
            DispatchQueue.main.async { self.respond(to: byte) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 18) { exit(4) }
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
    }

    private func respond(to command: UInt8) {
        switch command {
        case 0: break // Read only.
        case 1:
            guard NSApp.isActive, window.isKeyWindow else { exit(5) }
            field.stringValue += " edited"
        case 2:
            // The active source can transfer focus only to its sibling.
            let args = CommandLine.arguments
            guard args.count == 5, NSApp.isActive, window.isKeyWindow,
                  let pid = pid_t(args[3]), let app = NSRunningApplication(processIdentifier: pid),
                  app.bundleIdentifier == args[4], app.activate(options: []) else { exit(6) }
        case 3:
            guard NSApp.isActive && window.isKeyWindow else { exit(11) }
            let second = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 350, height: 80),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            second.title = "Other " + window.title
            second.tabbingMode = .disallowed
            second.setFrameOrigin(CGPoint(x: window.frame.minX + 64, y: window.frame.minY + 110))
            sibling = second
            second.order(.below, relativeTo: window.windowNumber)
        case 4:
            guard NSApp.isActive && sibling?.isKeyWindow == true else { exit(12) }
        case 5:
            guard NSApp.isActive && window.isKeyWindow else { exit(13) }
            sibling?.orderOut(nil)
            sibling = nil
        default: exit(7)
        }
        FileHandle.standardOutput.write(Data(field.stringValue.utf8))
    }
}
#else
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

/// SKYDIP_AX_TRANSFER_TEST=1 swift test -c release --filter SkyDipAXTransferTests
/// Requires an unlocked interactive session and existing Accessibility access.
/// Run separately from other foreground fixtures. No system input or clipboard.
struct SkyDipAXTransferTests {
    private static let enabled = ProcessInfo.processInfo.environment["SKYDIP_AX_TRANSFER_TEST"] == "1"

    private static func ready() -> Bool {
        guard let state = CGSessionCopyCurrentDictionary() as? [String: Any],
              state[kCGSessionOnConsoleKey as String] as? Bool == true,
              state[kCGSessionLoginDoneKey as String] as? Bool == true,
              state["CGSSessionScreenIsLocked"] as? Bool != true,
              CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return false }
        return AXIsProcessTrusted()
    }

    /// SwiftPM runs the test without NSApplication.run(). Give AppKit a turn
    /// to update NSWorkspace.frontmostApplication on each change of helper.
    @MainActor private static func refreshWorkspace() {
        CFRunLoopRunInMode(.defaultMode, 0.002, false)
    }

    private final class Helper {
        let process = Process()
        let id = "io.github.kmandve.SkyDip.FieldFixture." + UUID().uuidString
        let label: String
        let value: String
        let requests = Pipe(), replies = Pipe()

        init(binary: URL, label: String, value: String) throws {
            self.label = label
            self.value = value
            let contents = binary.deletingLastPathComponent().appendingPathComponent(id + ".app/Contents")
            let bin = contents.appendingPathComponent("MacOS")
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            let executable = bin.appendingPathComponent("TransferFixture")
            try FileManager.default.copyItem(at: binary, to: executable)
            let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "TransferFixture",
                                       "CFBundlePackageType": "APPL", "LSUIElement": false]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            process.executableURL = executable
            process.standardInput = requests
            process.standardOutput = replies
        }

        @MainActor func launch(peer: Helper? = nil) async throws -> SkyDipTarget {
            process.arguments = [label, value] + (peer.map { [String($0.process.processIdentifier), $0.id] } ?? [])
            try #require(SkyDipAXTransferTests.ready())
            try process.run()
            for _ in 0..<120 {
                SkyDipAXTransferTests.refreshWorkspace()
                if let target = current() { return target }
                try await Task.sleep(for: .milliseconds(25))
            }
            throw SkyError("Transfer fixture didn't become active.")
        }

        func stop() {
            if process.isRunning { process.terminate(); process.waitUntilExit() }
        }

        func current() -> SkyDipTarget? {
            guard process.isRunning, SkyDipAXTransferTests.ready(),
                  let app = NSWorkspace.shared.frontmostApplication,
                  app.processIdentifier == process.processIdentifier, app.bundleIdentifier == id,
                  let active = SkyDipDesktop.target(matching: process.processIdentifier),
                  active.bundleID == id, active.windowTitle == label else { return nil }
            return active
        }

        // One request outstanding at a time. All replies are short atomic pipe writes.
        func check(_ expected: String, command: UInt8 = 0) -> Bool {
            guard process.isRunning else { return false }
            do {
                try requests.fileHandleForWriting.write(contentsOf: Data([command]))
                let reader = replies.fileHandleForReading
                var fd = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
                guard poll(&fd, 1, 1000) == 1, fd.revents & Int16(POLLIN) != 0 else { return false }
                // read(upToCount:) can wait for more bytes or EOF, but the
                // helper keeps the pipe open for the next short reply.
                return reader.availableData == Data(expected.utf8)
            } catch { return false }
        }
    }

    @Test(.enabled(if: enabled && ready()))
    @MainActor func reviewedTransfer() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let binary = root.appendingPathComponent("TransferFixture")
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-parse-as-library", "-D", "SKYDIP_TRANSFER_FIXTURE", #filePath, "-o", binary.path]
        try compiler.run()
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)

        let suffix = Int.random(in: 10000...99999)
        let destination = try Helper(binary: binary, label: "Topic \(suffix)", value: "Initial \(suffix)")
        let source = try Helper(binary: binary, label: "Project \(suffix)", value: "Birch Ω \(UUID().uuidString.prefix(8))")
        let owner = SkyDipInput()
        let permit = SkyDipPermit(owner: owner, generation: owner.generation)
        defer { owner.cancel(); source.stop(); destination.stop() }
        for helper in [source, destination] {
            helper.process.terminationHandler = { _ in owner.cancel() }
        }
        let end = try await destination.launch()
        try #require(destination.check(destination.value))
        let start = try await source.launch(peer: destination)
        try #require(source.check(source.value) && start.pid != end.pid)

        if ProcessInfo.processInfo.environment["SKYDIP_WINDOW_TEST"] == "1" {
            try #require(source.check(source.value, command: 3))
            let native = SkyDipInput(scopedPID: start.pid)
            let initial = ContinuousClock.now
            let windows = await native.windows(generation: native.generation)
            try #require(windows.count == 2 && windows.allSatisfy { $0.target.pid == start.pid })
            let other = try #require(windows.first { $0.target.windowTitle == "Other " + start.windowTitle })
            let toSecond = await native.execute(.raiseWindow(other.target), target: start, generation: native.generation)
            try #require(toSecond.verified && source.check(source.value, command: 4), "\(toSecond.message)")
            let split = ContinuousClock.now
            let back = await native.execute(.raiseWindow(start), target: other.target, generation: native.generation)
            try #require(back.verified && source.check(source.value, command: 5), "\(back.message)")
            try #require(source.current() == start)
            let cross = SkyDipInput()
            let moved = await cross.execute(.raiseWindow(end), target: start, generation: cross.generation)
            try #require(moved.verified && destination.current() == end)
            let returned = await cross.execute(.raiseWindow(start), target: end, generation: cross.generation)
            try #require(returned.verified && source.current() == start)
            print("windows native verified 4/4, enumerate+raise+readback \(initial.duration(to: split)), total \(initial.duration(to: .now))")
        }

        func observe() -> SkyDipTarget? {
            guard permit.active else { return nil }
            if source.current() == start { return start }
            if destination.current() == end { return end }
            return nil
        }
        let input = SkyDipInput(fixtureApps: [destination.id], observe: observe) { command, expected, active in
            guard active(), permit.active, let expected, observe() == expected else { return .stale }
            switch command {
            case .openApp(let id) where id == destination.id && expected == start:
                guard source.check(source.value, command: 2) else { return .unconfirmed }
                return SkyDipDesktop.verify(permit, seconds: 2, message: "Helper active.") {
                    active() && observe() == end
                }
            case .replace(let field, let value) where expected == end && field.item.label == destination.label &&
                (value == source.value || value == "Revised"):
                return SkyDipDesktop.perform(command, end, permit)
            default: return .unavailable
            }
        }
        let desk = Desk(input: input)
        desk.drive = true
        desk.direct = true
        defer { desk.privacyPause() }
        desk.testSurface = { target in
            guard observe() == target else { throw SkyDipBlock.changed }
            return try await Task.detached {
                try SkyVision.inspect(target, pointer: .zero, time: ProcessInfo.processInfo.systemUptime)
            }.value
        }

        // Direct Control still requires an exact old/new review. Race a second
        // reviewed edit with a change made inside the destination process.
        for stale in [false, true] {
            let origin = stale ? end : start
            let step: SkyDipStep = stale ? .replace(destination.label, "Revised") :
                .copyField(source: source.label, destination: destination.label, app: destination.id)
            let job = SkyDipProgress(start: origin, steps: [step])
            let task = Task {
                try await desk.runSteps(job, scope: desk.interaction, generation: input.generation, pid: origin.pid)
            }
            defer { task.cancel(); desk.resolve(false) }
            for _ in 0..<250 where desk.review == nil {
                Self.refreshWorkspace()
                try await Task.sleep(for: .milliseconds(10))
            }
            let review = try #require(desk.review)
            let old = stale ? source.value : destination.value
            let new = stale ? "Revised" : source.value
            try #require(observe() == end && review.details.contains(destination.id) &&
                         review.details.contains(destination.label) && review.details.contains(old) &&
                         review.details.contains(new) && destination.check(old))
            if stale { try #require(destination.check(old + " edited", command: 1)) }
            desk.resolve(true)
            if stale {
                do {
                    _ = try await task.value
                    Issue.record("A stale edit was reported as verified.")
                } catch {
                    try #require(error.localizedDescription == SkyDipResult.stale.message)
                }
                try #require(desk.stepsDone.isEmpty && destination.check(old + " edited"))
            } else {
                _ = try await task.value
                try #require(desk.stepsDone.count == 1 && !desk.stepsDone[0].contains(new))
                try #require(destination.check(new))
            }
            try #require(source.check(source.value) && permit.active)
        }
    }
}
#endif
