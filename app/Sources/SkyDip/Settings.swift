import AppKit
import AVFoundation
import MiniSkydiveKit
import SwiftUI

struct OptionsView: View {
    static let width: CGFloat = 712
    static let height: CGFloat = 552
    @ObservedObject var desk: Desk
    @State var tab: Int
    var testInputName: String? = nil
    @State private var access = AXIsProcessTrusted()
    @State private var capture = CGPreflightScreenCaptureAccess()
    @State private var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var engine = "Checking on-device speech…"
    @State private var inputs: [SkyDipMicrophoneRoute] = []
    private let hasVoicePack = SkyDipSpeech.voicePackInstalled
    private let hasQuietPack = SkyDipSpeech.quietPackInstalled
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var selection

    private let sections: [(id: Int, title: String, symbol: String)] = [
        (0, "General", "slider.horizontal.3"), (2, "Voice", "waveform"), (1, "Reasoning", "brain"),
        (3, "Privacy", "hand.raised"), (4, "Mail", "envelope"), (5, "Shortcuts", "keyboard")
    ]

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) {
                HStack {
                    Text(desk.practice != nil ? "Voice check" : sections.first(where: { $0.id == tab })?.title ?? "General")
                        .font(.system(size: 21, weight: .semibold, design: .rounded))
                    Spacer()
                    if desk.paused {
                        Button("Resume", action: desk.resume).buttonStyle(.borderedProminent)
                    } else {
                        Button("Done") { leaveSettings() }.keyboardShortcut(.escape, modifiers: [])
                            .buttonStyle(SkyButton())
                    }
                }.padding(.horizontal, 22).frame(height: 57)
                Group {
                    if desk.paused {
                        VStack(spacing: 12) {
                            Image(systemName: "pause.circle").font(.largeTitle).foregroundStyle(.secondary)
                            Text("Microphone and vision paused").font(.headline)
                            Text("Resume to use SkyDip again.").foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let practice = desk.practice {
                        VoicePracticeView(desk: desk, session: practice)
                    } else {
                        switch tab {
                        case 1: models
                        case 2: voice
                        case 3: privacy
                        case 4: MailboxView(desk: desk)
                        case 5: shortcuts
                        default: general
                        }
                    }
                }.transition(still ? .identity : .opacity)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: Self.width, height: Self.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(SkyColor.solidBlue)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshPermissions() }
        .onDisappear { desk.endPractice(); desk.rememberPreferences() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                SkyDipMark().frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("SkyDip").font(.system(size: 17, weight: .semibold, design: .rounded))
                    Text(desk.paused ? "Paused" : (desk.route == .local || !desk.consent ? "On this Mac" : "DeepSeek · " + desk.route.rawValue))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 8).padding(.top, 11).padding(.bottom, 9)
            VStack(spacing: 4) {
                ForEach(sections, id: \.id) { item in
                    Button {
                        desk.endPractice()
                        if tab == 4 { desk.closeMailbox() }
                        withAnimation(still ? nil : .spring(response: 0.32, dampingFraction: 0.92)) {
                            tab = item.id
                        }
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: item.symbol)
                                .foregroundStyle(tab == item.id ? SkyColor.blue : Color.secondary)
                                .frame(width: 20)
                            Text(item.title).fontWeight(tab == item.id ? .medium : .regular)
                            Spacer()
                            if item.id == 0 && !access || item.id == 2 && microphone == .denied {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .foregroundStyle(SkyColor.warning)
                            }
                        }.padding(.horizontal, 12).frame(height: 36)
                            .foregroundStyle(tab == item.id ? SkyColor.blue : Color.primary)
                            .background {
                                if tab == item.id {
                                    Capsule().fill(SkyColor.blue.opacity(0.11))
                                        .matchedGeometryEffect(id: "selection", in: selection)
                                }
                            }
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(tab == item.id ? .isSelected : [])
                }
            }
            Spacer()
            Divider()
            VStack(alignment: .leading, spacing: 13) {
                Button {
                    if desk.paused { desk.resume() } else { desk.privacyPause() }
                } label: {
                    Label(desk.paused ? "Resume" : "Pause privately", systemImage: desk.paused ? "play" : "pause")
                }
                Button { NSApp.terminate(nil) } label: { Label("Quit SkyDip", systemImage: "power") }
            }.font(.callout).buttonStyle(.plain).foregroundStyle(.secondary).padding(.horizontal, 8)
        }.padding(13).frame(width: 181).background(.bar)
    }

    private var general: some View {
        Form {
            Section {
                permission("Accessibility", system: "cursorarrow.click.2", granted: access) {
                    if !AXIsProcessTrusted() { openPrivacy("Accessibility") }
                }
                Toggle("Control apps and windows", isOn: $desk.drive)
                    .onChange(of: desk.drive) { enabled in
                        if !enabled { desk.direct = false }
                        desk.stop(enabled ? "Control enabled." : "Control off.")
                        desk.rememberPreferences()
                    }
                Toggle("Direct control", isOn: $desk.direct).disabled(!desk.drive)
                    .onChange(of: desk.direct) { _ in desk.stop("Control mode changed."); desk.rememberPreferences() }
                Toggle("Show SkyDip’s cursor", isOn: $desk.showsCursor)
                    .onChange(of: desk.showsCursor) { _ in desk.rememberPreferences() }
                    .help("See where SkyDip clicks, types, drags or scrolls. Your pointer stays free.")
            } header: { Text("Desktop control") } footer: {
                Text(desk.direct ?
                     "Routine clicks, closing tabs or windows and filling blank fields run directly. Sensitive actions still need a click. Esc stops work." :
                     "Review changes before SkyDip makes them. Press Esc to stop.")
            }
            Section {
                TextField("My profile name", text: $desk.displayName, prompt: Text("Name on the profile"))
            } header: { Text("Personalization") } footer: {
                Text("Say “choose my profile” to select the matching name in Chrome.")
            }
            Section {
                Button { tab = 2 } label: {
                    HStack {
                        Label("Voice", systemImage: "mic")
                        Spacer()
                        Text(microphone == .authorized ? "Microphone allowed" : "Set up microphone")
                            .foregroundStyle(.secondary).font(.callout)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Button { tab = 3 } label: {
                    HStack {
                        Label("Window images", systemImage: "viewfinder")
                        Spacer()
                        Text(capture && desk.images ? "Available" : "Set up vision")
                            .foregroundStyle(.secondary).font(.callout)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            } header: { Text("Access") }
        }.formStyle(.grouped)
    }

    private var shortcuts: some View {
        Form {
            Section {
                shortcut("Focus the bar or hide it", "⌃ ⌥ ⌘ S")
                HoldShortcutPicker(desk: desk)
                shortcut("Toggle listening", "⌃ ⌥ ⌘ V")
                shortcut("Pause privately", "⌃ ⌥ ⌘ P")
                shortcut("Stop immediately", "Esc")
            } header: { Text("From any app") }
            NicknameSettings(desk: desk)
            Section {
                example("Show windows")
                example("Open Chrome and choose my profile")
                example("Compare these two tabs and tell me which is cheaper")
                example("Summarize this and put it in Notes")
            } header: { Text("Try a request") } footer: {
                Text(desk.acceptsExample ? "Choose an example to edit in the bar. Press Return to run it." :
                    "Finish your current request before choosing an example.")
            }
        }.formStyle(.grouped)
    }

    private func reloadInputs() {
        if testInputName == nil { inputs = SkyDipMicrophoneRoute.sources() }
    }

    private var voice: some View {
        Form {
            Section {
                Picker("Input", selection: $desk.microphoneUID) {
                    if let testInputName {
                        Text(testInputName).tag("")
                    } else {
                        Text("System default · " + SkyDipMicrophoneRoute.title(for: "")).tag("")
                        ForEach(inputs) { input in
                            Text(input.name).tag(input.id)
                        }
                        if !desk.microphoneUID.isEmpty && !inputs.contains(where: { $0.id == desk.microphoneUID }) {
                            Text("Disconnected").tag(desk.microphoneUID)
                        }
                    }
                }
                .disabled(desk.listening)
                .onAppear { reloadInputs() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    reloadInputs()
                }
                .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in
                    reloadInputs()
                }
                .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in
                    reloadInputs()
                }
                note("Use the built-in mic with AirPods for listening. This changes only SkyDip’s input.")
                Toggle("Boost quiet speech when holding to talk", isOn: $desk.quietSpeech)
                    .onChange(of: desk.quietSpeech) { _ in desk.rememberPreferences() }
                Toggle("Whisper mode", isOn: Binding(get: { desk.compareVoice }, set: desk.setWhisper))
                    .disabled(desk.listening || desk.paused || desk.practice != nil || desk.checkingAccess)
                if desk.compareVoice {
                    let checked = hasQuietPack && desk.useQuietPack || hasVoicePack && desk.useVoicePack
                    note(checked ?
                         "Hold to talk. SkyDip checks short English requests locally and runs clear commands. If the intent is unclear, just say it again." :
                         "Apple handles your request. Add a local voice pack for a second opinion on short English holds.")
                }
                Button(action: desk.beginPractice) { Label("Check my voice", systemImage: "waveform") }
                note("Try a request in your own words. Nothing runs and replies stay silent.")
            }
            Section {
                permission("Microphone", system: "mic", granted: microphone == .authorized) {
                    if microphone == .notDetermined {
                        AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { refreshPermissions() } }
                    } else { openPrivacy("Microphone") }
                }
                LabeledContent("Recognizer", value: engine)
                if hasQuietPack {
                    Toggle("Use Qwen for Whisper mode and Voice check", isOn: $desk.useQuietPack)
                        .disabled(desk.listening)
                    note("Checks holds up to eight seconds. Uses your spelling hints and up to about 3 GB of memory. Switches to lighter checks under memory pressure.")
                }
                if hasVoicePack {
                    Toggle("Double-check similar sounds with Parakeet", isOn: $desk.useVoicePack)
                        .disabled(desk.listening)
                    note("Checks short English requests such as “next tab” on your Mac. Releases memory 15 seconds after muting.")
                }
                Toggle("Use the Mac’s language for dictation", isOn: $desk.useSystemDictation)
                    .disabled(desk.listening)
                note("Speech stays on your Mac. Use English for desktop commands.")
            } header: { Text("On-device speech") }
            Section {
                TextField("Names and spellings", text: $desk.vocabulary,
                          prompt: Text("Apps, people, technical terms"), axis: .vertical)
                    .lineLimit(1...3).disabled(desk.listening)
                note("Separate names with commas. These spelling hints stay on your Mac. Delete a name to forget it.")
            } header: { Text("Personal vocabulary") }
            Section {
                Toggle("Speak replies when the microphone is off", isOn: $desk.aloud)
                    .onChange(of: desk.aloud) { _ in desk.rememberPreferences() }
                note("Hold to talk for one request. For a conversation, click the microphone once to listen and again to mute.")
            } header: { Text("Conversation") }
            Section {
                HoldShortcutPicker(desk: desk)
                shortcut("Toggle listening", "⌃ ⌥ ⌘ V")
            } header: { Text("Voice shortcuts") }
        }.formStyle(.grouped)
            .task(id: desk.useSystemDictation) {
                engine = await SkyDipSpeech.engineName(locale: desk.useSystemDictation ? .current : Locale(identifier: "en-US"))
            }
    }

    private var models: some View {
        Form {
            Section {
                Picker("Reasoning", selection: Binding(get: { desk.route }, set: { route in
                    guard route != desk.route, !desk.working, !desk.checkingAccess else { return }
                    desk.route = route
                    desk.resetProfile()
                })) {
                    Text("On this Mac").tag(Route.local)
                    Text("Sail").tag(Route.sail)
                    Text("Vultr").tag(Route.vultr)
                    Text("Vercel").tag(Route.vercel)
                }.pickerStyle(.segmented).labelsHidden()
                    .disabled(desk.service.localOnly || desk.working || desk.checkingAccess)
                note(desk.service.localOnly ? SkyDipPolicy.blocked :
                    "Everyday commands run locally. Choose a model for questions and tasks that need interpretation.")
            }
            if desk.route == .local {
                Section {
                    Label("Apple Intelligence", systemImage: "apple.logo")
                    note("Uses the model installed on your Mac. Availability depends on your system settings and language.")
                }
            } else { CloudSettings(desk: desk) }
        }.formStyle(.grouped)
    }

    private var privacy: some View {
        Form {
            Section {
                permission("Screen Recording", system: "rectangle.dashed.badge.record", granted: capture) {
                    if !CGRequestScreenCaptureAccess() { openPrivacy("ScreenCapture") }
                    refreshPermissions()
                }
                Toggle("Read images of the active window", isOn: $desk.images)
                    .onChange(of: desk.images) { enabled in
                        if !enabled { desk.shareWindow = false; desk.stop("Window images disabled.") }
                        desk.rememberPreferences()
                    }
                note("SkyDip samples the active window during speech and visual tasks. Images stay local unless you choose to share them in a review.")
            } header: { Text("Vision") }
            Section {
                TextField("Excluded apps", text: $desk.exclusions, prompt: Text("Bundle IDs, separated by commas"))
                    .onChange(of: desk.exclusions) { _ in desk.stop("Exclusions changed.") }
                note("Terminals, password managers and System Settings are excluded automatically. Add more apps by bundle ID.")
            } header: { Text("App access") }
            Section {
                Button("Clear conversation and task history") {
                    desk.stop("History cleared.")
                    desk.clearConversation()
                    desk.caption = ""; desk.prompt = ""; desk.answer = ""
                    desk.awareness.reset()
                    desk.sources = SkyDipSources()
                }
                note("Privacy pause also stops the microphone, clears temporary screen context and disconnects cloud reasoning.")
            } header: { Text("Memory") }
        }.formStyle(.grouped)
    }

    private func permission(_ name: String, system: String, granted: Bool, request: @escaping () -> Void) -> some View {
        LabeledContent {
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .font(.callout).foregroundStyle(MSDesign.emerald)
            } else {
                Button(name == "Microphone" && microphone == .notDetermined ? "Allow…" : "Open Settings…", action: request)
                    .controlSize(.small)
            }
        } label: { Label(name, systemImage: system) }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func shortcut(_ name: String, _ glyphs: String) -> some View {
        LabeledContent(name) {
            Text(glyphs).font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
        }
    }

    private func example(_ text: String) -> some View {
        Button {
            guard desk.prefillExample(text) else { return }
            leaveSettings(editing: true)
        } label: {
            HStack {
                Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!desk.acceptsExample)
            .help("Edit this request in SkyDip").accessibilityHint("Opens the request for editing.")
    }

    private func leaveSettings(editing: Bool = false) {
        desk.endPractice()
        desk.rememberPreferences()
        desk.closeMailbox()
        NSApp.keyWindow?.orderOut(nil)
        NSApp.hide(nil)
        if editing { desk.editRequest() } else { desk.showBar() }
    }

    private func refreshPermissions() {
        access = AXIsProcessTrusted()
        capture = CGPreflightScreenCaptureAccess()
        microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) {
            NSWorkspace.shared.open(url)
        }
    }
}
