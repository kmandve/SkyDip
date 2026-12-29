import AppKit
import AVFoundation
import SwiftUI
import MiniSkydiveKit

@main
enum SkyDipApp {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--startup-test"),
           !SkyDipPolicy.localOnly || CommandLine.arguments.count != 2 {
            fputs("Use SKYDIP_LOCAL_ONLY=1 and --startup-test alone.\n", stderr)
            exit(2)
        }
        if SkyDipPolicy.localOnly && CommandLine.arguments.contains(where: {
            $0.hasPrefix("--connect-") || $0.hasPrefix("--check-saved-") || $0.hasPrefix("--evaluate-sail")
        }) {
            fputs(SkyDipPolicy.blocked + "\n", stderr)
            exit(1)
        }
        if CommandLine.arguments.contains("--permissions") {
            let flags = ["accessibility": AXIsProcessTrusted(),
                         "screenCapture": CGPreflightScreenCaptureAccess(),
                         "microphone": AVCaptureDevice.authorizationStatus(for: .audio) == .authorized]
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            guard let data = try? encoder.encode(flags) else { exit(1) }
            print(String(decoding: data, as: UTF8.self))
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if CommandLine.arguments.dropFirst().contains("--voice-check") {
            let practice = VoicePracticeHost()
            DispatchQueue.main.async { practice.show() }
            withExtendedLifetime(practice) { app.run() }
            return
        }
        if CommandLine.arguments.count == 2, CommandLine.arguments.last == "--check-saved-sail" {
            app.setActivationPolicy(.prohibited)
            Task { @MainActor in
                do {
                    let desk = Desk()
                    guard CloudEnrollment.selected() == .sail else { throw SkyDipBlock.invalid }
                    try desk.restoreCloud()
                    guard desk.route == .sail, desk.consent, let access = desk.cloudAccess else {
                        throw SkyDipBlock.invalid
                    }
                    defer { desk.service.stop() }
                    _ = try await CloudAccess.check(.sail, access.key) { method, packet in
                        try await desk.service.call(method, packet)
                    }
                    if CloudEnrollment.approvedBackups().contains(.vultr) {
                        guard let backup = desk.backups.first(where: { $0.route == .vultr })
                        else { throw SkyDipBlock.invalid }
                        _ = try await CloudAccess.check(.vultr, backup.key) { method, packet in
                            try await desk.service.call(method, packet)
                        }
                        print("Vultr Free backup restored and zero rates verified. No inference.")
                    }
                    print("Saved Sail profile restored. Promotional balance and model access verified without inference.")
                } catch {
                    fputs("Couldn’t verify the saved Sail profile. Check Settings → Reasoning.\n", stderr)
                    exit(1)
                }
                exit(0)
            }
            app.run()
            return
        }
        let options = Array(CommandLine.arguments.dropFirst())
        if options.contains(where: { $0.hasPrefix("--connect-") || $0.hasPrefix("--check-saved-") || $0 == "--evaluate-sail" }) {
            app.setActivationPolicy(.prohibited)
            let backup = options == ["--connect-vultr", "--free-backup"]
            let evaluate = options == ["--evaluate-sail", "--starter-only"]
            guard backup || evaluate || options == ["--connect-sail", "--starter-only"] else {
                fputs("Choose --connect-sail --starter-only or --connect-vultr --free-backup.\n", stderr)
                exit(2)
            }
            Task { @MainActor in
                do {
                    if backup && CloudEnrollment.selected() != .sail { throw SkyDipBlock.invalid }
                    let access = try await CloudEnrollment.read(backup ? .vultr : .sail)
                    if evaluate {
                        let evaluation = SyntheticEvaluation()
                        try await evaluation.run(fresh: false, access: access)
                        try await evaluation.run(fresh: true, access: access)
                    } else {
                        try CloudEnrollment.enroll(access)
                        print(backup ? "Verified Vultr Free and saved the text backup. No inference." :
                            "Verified Sail promotional credit and saved the primary key. No inference.")
                    }
                    exit(0)
                }
                catch let error as SkyError {
                    fputs("Provider setup failed. \(error.message)\n", stderr)
                    exit(1)
                } catch {
                    fputs("Couldn’t complete setup. Check the primary account and Keychain access.\n", stderr)
                    exit(1)
                }
            }
            app.run()
            return
        }
        if CommandLine.arguments.contains(where: ["--benchmark", "--self-test", "--model-test", "--sustained-test", "--endurance"].contains) {
            app.setActivationPolicy(.prohibited)
            Task { @MainActor in
                do {
                    if let i = CommandLine.arguments.firstIndex(of: "--endurance") {
                        try await SkyDipBench.endurance(seconds: Int(CommandLine.arguments.dropFirst(i + 1).first ?? "") ?? 0)
                    } else if let i = CommandLine.arguments.firstIndex(of: "--sustained-test") {
                        try await SkyDipBench.sustained(seconds: Int(CommandLine.arguments.dropFirst(i + 1).first ?? "60") ?? 0)
                    } else if let i = CommandLine.arguments.firstIndex(of: "--benchmark") {
                        try await SkyDipBench.run(trials: Int(CommandLine.arguments.dropFirst(i + 1).first ?? "30") ?? 0)
                    } else if CommandLine.arguments.contains("--model-test") {
                        try await SkyDipBench.checkReasoning()
                        try await TaskChecks.run(model: true)
                        try await MailExcerpt.modelTest()
                    } else {
                        try await selfTest()
                    }
                    exit(0)
                } catch {
                    fputs("SkyDip test failed. \(error)\n", stderr)
                    exit(1)
                }
            }
            app.run()
            return
        }
        let delegate = SkyDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    @MainActor static func selfTest() async throws {
        try AppleMail.selfTest()
        try await Desk.checkSampleIsolation()
        try WorkbookEdits.selfTest()
        try await TaskChecks.run()
        let service = Service()
        defer { service.stop() }
        try await MailExcerpt.selfTest(service)
        let files: JSONObject = [
            "invoices": "invoice_id,due_date,amount\nA,2026-06-20,55\nB,2026-06-21,40\nC,2026-06-21,60",
            "payments": "invoice_id,amount\nB,40\nA,10", "as_of": "2026-07-01", "month": "2026-06"
        ]
        guard let sample = Bundle.main.url(forResource: "Sales", withExtension: "xlsx"),
              let operations = try WorkbookEdits.parse("set A2 to Blue; set B2 to 15; highlight A3:C3")
        else { throw SkyDipBlock.invalid }
        let book = try await WorkbookEdits.read(sample)
        let preview = try await service.call("workbook.preview", ["book":book,"sheet":"Sales","edits":operations])
        guard let changed = preview["book"] as? String, let diff = preview["changes"] as? [String],
              diff.count == 5, changed != book else { throw SkyDipBlock.invalid }
        let readback = try await service.call("workbook.inspect", ["book":changed])
        guard let sheets = readback["sheets"] as? [JSONObject], let rows = sheets.first?["rows"] as? [[String]],
              rows.contains(["A2: Blue", "B2: 15", "C2: [formula]"]) else { throw SkyDipBlock.invalid }
        guard let filtered = try WorkbookEdits.parse("highlight B2:B3 above 15") else { throw SkyDipBlock.invalid }
        let match = try await service.call("workbook.preview", ["book":book,"sheet":"Sales","edits":filtered])
        guard let changes = match["changes"] as? [String], changes.count == 1,
              changes.first?.hasPrefix("B3 ") == true else { throw SkyDipBlock.invalid }
        print("Verified exact workbook edits, full-range filtering and formula preservation through the packaged service.")
        var data = files
        for pass in 0...2 {
            if pass == 1 { data["exclude"] = ["A"] }
            if pass == 2 { service.stop() }
            let result = try await service.call("reconcile", data)
            guard result["verified"] as? Bool == true,
                  result["ids"] as? [String] == (pass == 0 ? ["A","C"] : ["C"]) else { throw SkyDipBlock.invalid }
        }
        print("SkyDip passed local service startup, CSV readback, correction and reconnect.")
    }
}

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class SkyDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let desk = Desk()
    let bar = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: Companion.width, height: 76),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
    var options: NSWindow?
    var highlighters: [NSPanel] = []
    var icon: NSStatusItem?
    var monitors: [Any] = []
    let hotkeys = GlobalHotkeyMonitor()
    var lastPointer = CGPoint.zero
    private var cursor: AgentCursor?

    func applicationDidFinishLaunching(_ notification: Notification) {
        desk.showBar = { [weak self] in self?.openBar() }
        desk.editRequest = { [weak self] in self?.editRequest() }
        desk.showSettings = { [weak self] in self?.settings(0) }
        desk.showVoiceSettings = { [weak self] in self?.settings(2) }
        desk.showMail = { [weak self] in self?.settings(4) }
        desk.hideMarks = { [weak self] in
            self?.highlighters.forEach { $0.orderOut(nil) }
            self?.highlighters.removeAll()
        }
        desk.number = { [weak self] boxes in
            for (i, box) in boxes.enumerated() { self?.highlight(box, number: i + 1) }
        }
        desk.mark = { [weak self] rect in self?.highlight(rect) }
        desk.showCursor = { [weak self] point, kind in
            guard let self else { return }
            if self.cursor == nil { self.cursor = AgentCursor() }
            self.cursor?.show(point, kind: kind)
        }
        desk.hideCursor = { [weak self] in self?.cursor?.hide() }
        desk.connect()
        bar.isOpaque = false
        bar.backgroundColor = .clear
        bar.hasShadow = false
        bar.isFloatingPanel = true
        bar.hidesOnDeactivate = false
        bar.isReleasedWhenClosed = false
        bar.isMovableByWindowBackground = false
        bar.level = .floating
        bar.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        bar.sharingType = .none
        let view = Companion(desk: desk, close: { [weak self] in self?.hideBar() },
                             resize: { [weak self] height in
            DispatchQueue.main.async { self?.resize(height) }
        }, move: { [weak self] point in self?.move(to: point) })
        bar.contentView = NSHostingView(rootView: view)
        if CommandLine.arguments.contains("--startup-test") {
            checkRestoration()
            return
        }
        // Exercise the installed app's normal launch and termination handlers
        // without showing a window or subscribing to global input.
        if CommandLine.arguments.contains("--idle-test") {
            bar.contentView?.layoutSubtreeIfNeeded()
            // Allow a short steady-state resource sample after launch.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [self] in
                guard !bar.isVisible, !desk.listening, !desk.drive, !desk.screen, !desk.images,
                      !desk.working, !desk.aloud, desk.route == .local, desk.review == nil,
                      let size = bar.contentView?.fittingSize, size.width > 0, size.height > 0 else {
                    fputs("SkyDip idle launch check failed.\n", stderr)
                    exit(1)
                }
                print("SkyDip launched idle with local routing and input and capture off.")
                quit()
            }
            return
        }
        desk.restorePreferences()
        Task { [weak self] in
            guard let desk = self?.desk, !desk.paused else { return }
            desk.voice.vocabulary = desk.speechVocabulary
            await desk.voice.prepare(locale: desk.useSystemDictation ? .current : Locale(identifier: "en-US"),
                                     name: desk.displayName)
        }
        CompanionMenu.install(settingsAction: #selector(optionsMenu), quitAction: #selector(quit), title: "SkyDip")
        if let monitor = CompanionMenu.monitor(settings: { [weak self] in self?.settings(0) }) {
            monitors.append(monitor)
        }
        place()
        openBar()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "paperplane.fill", accessibilityDescription: "SkyDip")
        let menu = NSMenu()
        for (text, action) in [("Show SkyDip", #selector(editRequest)), ("Settings…", #selector(optionsMenu)),
                               ("Search mail…", #selector(mailMenu)), ("Stop", #selector(halt)),
                               ("Pause or resume", #selector(togglePrivacy)), ("Quit SkyDip", #selector(quit))] {
            let entry = menu.addItem(withTitle: text, action: action, keyEquivalent: "")
            entry.target = self
        }
        item.menu = menu
        icon = item
        installMonitors()
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification] {
            workspace.addObserver(self, selector: #selector(lock), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(lock),
            name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(displayChange),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    /// The launch path above is shared with the installed app. Exercise
    /// restoration and screen-lock handling before registering any hotkeys.
    /// Never read or change the owner's service profile.
    private func checkRestoration() {
        let domain = "SkyDip-startup-\(UUID().uuidString)"
        guard let prefs = UserDefaults(suiteName: domain), desk.service.localOnly else { exit(1) }
        var reads = 0
        func restore() {
            desk.paused = false
            desk.restorePreferences(prefs) { _ in reads += 1; return nil }
            bar.contentView?.layoutSubtreeIfNeeded()
            guard !bar.isVisible, !desk.working, !desk.listening, !desk.screen, !desk.consent,
                  desk.route == .local, desk.cloudAccess == nil, desk.backups.isEmpty,
                  desk.review == nil, desk.service.providerAttempts == 0, reads == 0 else {
                fputs("Unexpected activity during local startup.\n", stderr)
                exit(1)
            }
        }
        restore()
        CloudEnrollment.remember(CloudAccess(route: .sail, key: "", balance: "1"),
                                 approved: true, defaults: prefs)
        CloudEnrollment.allowBackup(.vultr, enabled: true, defaults: prefs)
        prefs.set(false, forKey: "AllowControl")
        prefs.set(false, forKey: "WindowVision")
        prefs.set(true, forKey: "WhisperCompare")
        restore()
        lock()
        guard desk.paused, !desk.drive, !desk.images else { exit(1) }
        restore()
        guard desk.compareVoice, !desk.drive, !desk.images, CloudEnrollment.selected(prefs) == .sail,
              CloudEnrollment.approvedBackups(prefs) == [.vultr] else { exit(1) }
        prefs.removePersistentDomain(forName: domain)
        print("Local startup passed. Clean, remembered and after simulated lock. Key reads 0. Provider attempts 0.")
        DispatchQueue.main.async { self.quit() }
    }

    func installMonitors() {
        hotkeys.onEscapePressed = { [weak self] _ in self?.halt() }
        hotkeys.onToggleFloatingBar = { [weak self] in
            guard let self else { return }
            if self.bar.isVisible && (self.bar.isKeyWindow || self.desk.listening || self.desk.working) {
                self.hideBar()
            } else { self.editRequest() }
        }
        hotkeys.onToggleVoiceMute = { [weak self] in
            guard let self, self.desk.practice == nil else { return }
            self.openBar()
            self.desk.listen()
        }
        hotkeys.onVoiceHold = { [weak self] down in
            guard let self else { return }
            if let practice = self.desk.practice {
                guard practice.mode == .held || practice.mode == .samples, self.options?.isKeyWindow == true else { return }
                if down { practice.start(hold: true, desk: self.desk) }
                else { practice.releaseHold() }
                return
            }
            if down {
                guard !self.desk.listening, !self.desk.paused, self.desk.review == nil,
                      !self.desk.checkingAccess else { return }
                self.openBar()
                self.desk.listen(hold: true, keyboard: true)
            } else if self.desk.keyboardHold {
                self.desk.finishHold()
            }
        }
        hotkeys.onToggleDrawMode = { [weak self] in self?.togglePrivacy() }
        // Use a dedicated chord set to avoid taking over the upstream app's shortcuts.
        let keys: [GlobalHotkeyAction: UInt16] = [.toggleVoice: 9, .toggleBar: 1, .toggleDraw: 35]
        func binding(_ code: UInt16, flags: NSEvent.ModifierFlags = [.control, .option, .command]) -> GlobalShortcut? {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: code)
            else { return nil }
            return GlobalShortcut(event: event)
        }
        let shortcuts = keys.compactMapValues { binding($0) }
        desk.rebindHold = { [weak self] key in
            guard let self, !self.desk.listening else { return false }
            let hold = key.flags.flatMap { binding(49, flags: $0) }
            self.hotkeys.start(shortcuts: shortcuts, hold: hold)
            return key == .none || self.hotkeys.holdRegistered
        }
        desk.holdShortcutAvailable = desk.rebindHold(desk.holdShortcut) && desk.holdShortcut != .none
        let types: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                          .scrollWheel, .leftMouseDragged, .mouseMoved]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: types, handler: { [weak self] event in
            guard let self, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != MiniSkydiveConstants.syntheticEventTag
            else { return }
            if event.type == .mouseMoved {
                if self.desk.review != nil { return }
                let current = NSEvent.mouseLocation
                let previous = self.lastPointer
                self.lastPointer = current
                if hypot(current.x - previous.x, current.y - previous.y) < 3 { return }
            }
            self.desk.physicalInput(pointerOnly: event.type == .mouseMoved)
        }) { monitors.append(monitor) }
    }

    func place() {
        cursor?.hide()
        guard let frame = NSScreen.main?.visibleFrame else { return }
        if let saved = UserDefaults.standard.string(forKey: "CompanionOrigin") {
            let origin = NSPointFromString(saved)
            if let screen = NSScreen.screens.first(where: { $0.visibleFrame.contains(origin) }) {
                bar.setFrameOrigin(CompanionPosition.fit(origin, size: bar.frame.size, on: screen.visibleFrame))
                return
            }
        }
        bar.setFrameOrigin(NSPoint(x: frame.midX - Companion.width / 2, y: frame.minY + 24))
    }

    func move(to origin: CGPoint) {
        guard let frame = (bar.screen ?? NSScreen.main)?.visibleFrame else { return }
        let fitted = CompanionPosition.fit(origin, size: bar.frame.size, on: frame)
        bar.setFrameOrigin(fitted)
        UserDefaults.standard.set(NSStringFromPoint(fitted), forKey: "CompanionOrigin")
    }

    func resize(_ height: CGFloat) {
        guard height.isFinite, height > 20 else { return }
        var f = bar.frame
        f.size = NSSize(width: Companion.width, height: ceil(height))
        if let screen = bar.screen?.visibleFrame {
            f.origin = CompanionPosition.fit(f.origin, size: f.size, on: screen)
        }
        if bar.frame != f { bar.setFrame(f, display: true) }
    }

    func highlight(_ quartz: CGRect, number: Int? = nil) {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let rect = NSRect(x: quartz.minX, y: top - quartz.maxY, width: quartz.width, height: quartz.height)
        let mark = NSPanel(contentRect: rect.insetBy(dx: -3, dy: -3), styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        mark.isOpaque = false
        mark.backgroundColor = .clear
        mark.level = .floating
        mark.ignoresMouseEvents = true
        mark.hidesOnDeactivate = false
        mark.sharingType = .none
        mark.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        mark.contentView = NSHostingView(rootView: ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).strokeBorder(Color.orange, lineWidth: 3)
            if let number {
                Text(String(number)).font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.black).frame(width: 18, height: 18).background(Color.orange, in: Circle())
            }
        })
        highlighters.append(mark)
        mark.orderFrontRegardless()
    }

    func settings(_ tab: Int) {
        guard desk.review == nil else { return }
        desk.endPractice()
        desk.mute()
        desk.stop(Desk.welcome, preserve: true)
        if options == nil {
            let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: OptionsView.width, height: OptionsView.height),
                               styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            win.title = "SkyDip Settings"
            win.isReleasedWhenClosed = false
            win.delegate = self
            win.center()
            options = win
        }
        options?.contentView = NSHostingView(rootView: OptionsView(desk: desk, tab: tab))
        bar.orderOut(nil)
        NSApp.activate(ignoringOtherApps: true)
        options?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        desk.endPractice()
        desk.rememberPreferences()
        desk.closeMailbox()
        if !desk.paused && !desk.canContinue && !desk.issue { desk.status = Desk.welcome }
        if NSApp.isActive { NSApp.hide(nil) }
        openBar()
    }
    func windowDidResignKey(_ notification: Notification) {
        if let practice = desk.practice, practice.mode != .ambient, practice.ready { practice.stop() }
    }
    func hideBar() { desk.endPractice(); desk.mute(); desk.stop(); bar.orderOut(nil) }
    @objc func openBar() { NSApp.unhideWithoutActivation(); bar.orderFrontRegardless() }
    @objc func editRequest() {
        desk.endPractice()
        if options?.isVisible == true {
            options?.orderOut(nil)
            desk.rememberPreferences()
            desk.closeMailbox()
            if NSApp.isActive { NSApp.hide(nil) }
        }
        openBar()
        guard !desk.paused, !desk.checkingAccess, desk.review == nil, !desk.working, !desk.listening else { return }
        bar.makeKey()
        desk.focusRequest = UUID()
    }
    @objc func optionsMenu() { settings(0) }
    @objc func mailMenu() { settings(4) }
    @objc func halt() { desk.practice?.stop(); desk.mute(); desk.stop() }
    @objc func lock() { desk.privacyPause() }
    @objc func displayChange() { desk.practice?.stop(); desk.stop("Display changed."); place() }
    @objc func togglePrivacy() { if desk.paused { desk.resume() } else { desk.privacyPause() }; openBar() }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) {
        if !CommandLine.arguments.contains("--idle-test") && !CommandLine.arguments.contains("--startup-test") {
            desk.rememberPreferences()
        }
        desk.privacyPause()
        hotkeys.stop()
        monitors.forEach { NSEvent.removeMonitor($0) }
        if CommandLine.arguments.contains("--idle-test") { print("SkyDip completed shutdown.") }
    }
}
