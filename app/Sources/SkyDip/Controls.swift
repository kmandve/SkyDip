import AppKit
import MiniSkydiveKit
import SwiftUI

/// Presentation follows the controller. Starting a recording is always
/// explicit and an approval is never hidden behind a newer transcript.
struct CompanionPhase {
    let label: String
    let color: Color
    @MainActor init(_ desk: Desk) {
        if desk.paused { (label, color) = ("Paused", MSDesign.amber) }
        else if desk.review != nil { (label, color) = ("Review", MSDesign.amber) }
        else if desk.working { (label, color) = ("Working", MSDesign.indigoHi) }
        else if desk.checkingWords { (label, color) = ("Checking words", MSDesign.indigoHi) }
        else if desk.startingVoice { (label, color) = ("Starting", MSDesign.amber) }
        else if desk.listening { (label, color) = ("Listening", MSDesign.emerald) }
        else { (label, color) = ("Voice off", .secondary) }
    }
}

enum CompanionPosition {
    static func fit(_ origin: CGPoint, size: CGSize, on frame: CGRect) -> CGPoint {
        CGPoint(x: max(frame.minX, min(origin.x, frame.maxX - size.width)),
                y: max(frame.minY, min(origin.y, frame.maxY - size.height)))
    }
}

struct Companion: View {
    static let width: CGFloat = 500
    @ObservedObject var desk: Desk
    var close: () -> Void
    var resize: (CGFloat) -> Void
    var move: (CGPoint) -> Void = { _ in }
    @FocusState private var typing: Bool
    @State private var held = false
    @State private var activity = false
    @State private var dismissed = false
    @State private var details = false
    @State private var copied = false
    @State private var hover = false
    @State private var gripHover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasText: Bool { !desk.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var shouldShow: Bool {
        if desk.paused { return false }
        if desk.review != nil || desk.transcriptChoice != nil || desk.windowOffer != nil || desk.working || desk.canContinue || activity { return true }
        guard !dismissed else { return false }
        return !desk.caption.isEmpty || !desk.answer.isEmpty || !desk.drive ||
            (desk.status != Desk.welcome && !desk.status.isEmpty && !desk.listening)
    }

    var body: some View {
        VStack(spacing: 0) {
            if shouldShow {
                VStack(spacing: 0) {
                    panel
                    Divider().opacity(0.63).padding(.horizontal, 18)
                }
                .transition(reduceMotion ? .identity : .asymmetric(
                    insertion: .opacity.combined(with: .offset(y: 7)).combined(with: .scale(scale: 0.98, anchor: .bottom)),
                    removal: .opacity))
            }
            bar
        }
        .modifier(CompanionSurface(active: desk.listening && !desk.startingVoice && !desk.checkingWords,
                                   reviewing: desk.review != nil, focused: typing))
        .padding(12)
        .frame(width: Self.width).fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { proxy in
            Color.clear.onAppear { resize(proxy.size.height) }
                .onChange(of: proxy.size.height) { resize($0) }
        })
        .onChange(of: desk.interaction) { id in
            if desk.measuring?.id == id { desk.measuring?.record(.feedback) }
            dismissed = false; details = false; activity = false
        }
        .onChange(of: desk.answer) { _ in copied = false }
        .onChange(of: desk.focusRequest) { _ in
            if !desk.paused && desk.review == nil && !desk.checkingAccess { typing = true }
        }
        .onChange(of: desk.caption) { _ in dismissed = false }
        .onChange(of: desk.review?.id) { _ in details = false }
        .onChange(of: desk.status) { _ in dismissed = false }
        .onChange(of: desk.paused) { yes in
            if yes { held = false; activity = false; typing = false }
        }
        .task(id: desk.mayCollapse && !activity && !hover && !typing) {
            guard desk.mayCollapse && !activity && !hover && !typing else { return }
            let scope = desk.interaction
            do { try await Task.sleep(for: .milliseconds(1900)) } catch { return }
            if desk.interaction == scope && desk.mayCollapse { dismissed = true }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.93), value: shouldShow)
        .tint(SkyColor.solidBlue)
    }

    private var placeholder: String {
        if desk.review != nil { return "Waiting for you" }
        if desk.working { return "Correct or pause…" }
        if desk.checkingWords { return "Checking words…" }
        if desk.startingVoice { return "Starting microphone…" }
        if desk.pushing { return desk.compareVoice ? "Ready to whisper" : "Ready to talk" }
        if desk.listening { return desk.compareVoice && desk.useQuietPack ? "Listening for whispers…" : "Listening…" }
        if desk.compareVoice { return "Ask SkyDip quietly" }
        return "Ask SkyDip"
    }

    private var bar: some View {
        HStack(spacing: 10) {
            microphone
            if desk.paused {
                Text("Paused").font(.system(size: 14, weight: .medium))
                Spacer()
                Button("Resume", action: desk.resume).buttonStyle(SkyButton(fill: SkyColor.solidBlue))
            } else {
                field
                trailing
            }
            Menu { menuItems } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary).frame(width: 27, height: 34).contentShape(Rectangle())
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("SkyDip options").help("Windows, voice and settings")
            FloatingBarDragHandle(onMove: move).frame(width: 17, height: 39)
                .opacity(gripHover ? 1 : 0.5)
                .onHover { gripHover = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: gripHover)
        }
        .padding(.leading, 10).padding(.trailing, 12).frame(width: Self.width - 24, height: 56)
        .contextMenu { menuItems }
    }

    private var microphone: some View {
        Button {
            if desk.paused { desk.resume() }
            else if desk.listening { desk.mute(); desk.status = Desk.welcome }
            else { typing = false; desk.listen() }
        } label: {
            VoiceDisc(listening: desk.listening, starting: desk.startingVoice || desk.checkingWords,
                      paused: desk.paused, level: desk.level)
        }.buttonStyle(.plain)
            .help(desk.paused ? "Resume SkyDip" : "Toggle continuous voice (⌃⌥⌘V)")
            .accessibilityLabel(desk.listening ? "Mute microphone" : (desk.paused ? "Resume" : "Start hands-free listening"))
            .accessibilityValue(CompanionPhase(desk).label)
            .disabled((desk.review != nil || desk.checkingAccess) && !desk.listening)
    }

    private var field: some View {
        TextField("", text: $desk.prompt, prompt: Text(placeholder).foregroundColor(.secondary))
            .font(.system(size: 14.5)).textFieldStyle(.plain).focused($typing)
            .padding(.leading, 2)
            .frame(height: 36).contentShape(Rectangle())
            .accessibilityLabel("Ask SkyDip")
            .onSubmit { if hasText { submit() } }
            .onChange(of: desk.prompt) { value in
                if desk.working && !value.isEmpty { desk.stop("Editing request.", preserve: true) }
                desk.prepareReasoning(value)
            }
            .disabled(desk.review != nil || desk.checkingAccess)
    }

    @ViewBuilder private var trailing: some View {
        if desk.working && desk.review == nil {
            Button { desk.stop("Stopped.", preserve: true) } label: {
                Label("Stop", systemImage: "stop.fill")
            }.buttonStyle(SkyButton(fill: Color(red: 0.78, green: 0.15, blue: 0.24))).help("Stop now (Esc)")
        } else if desk.review != nil {
            Image(systemName: "hand.raised").foregroundStyle(SkyColor.warning).accessibilityLabel("Review required")
        } else if desk.checkingWords {
            Button("Cancel") { desk.mute(); desk.status = Desk.welcome }.buttonStyle(SkyButton())
                .help("Discard this recording (Esc)")
        } else if hasText {
            Button(action: submit) {
                Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white).frame(width: 32, height: 32)
                    .background(SkyColor.solidBlue, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel("Run request").help("Run request (Return)")
        } else if !desk.listening || held {
            holdButton
        } else {
            Button("Mute") { desk.mute(); desk.status = Desk.welcome }.buttonStyle(SkyButton())
        }
    }

    @ViewBuilder private var menuItems: some View {
        if !desk.paused {
            Button {
                if desk.windowOffer != nil { desk.clearWindows(); desk.caption = ""; desk.status = Desk.welcome }
                else { typing = false; desk.run("Show windows") }
            } label: {
                Label(desk.windowOffer == nil ? "Show windows" : "Dismiss windows", systemImage: "macwindow.on.rectangle")
            }.disabled(hasText || !desk.drive || desk.working || desk.review != nil)
            Button { activity.toggle() } label: {
                Label(activity ? "Hide activity" : "Current task", systemImage: "list.bullet.rectangle")
            }
            Divider()
            Toggle("Whisper mode", isOn: Binding(get: { desk.compareVoice }, set: desk.setWhisper))
                .disabled(desk.listening || desk.paused || desk.practice != nil || desk.checkingAccess)
            Toggle("Speak replies", isOn: Binding(get: { desk.aloud }, set: {
                desk.aloud = $0
                if !$0 { desk.output.stop() }
                desk.rememberPreferences()
            }))
            Button("Voice settings…", action: desk.showVoiceSettings).disabled(desk.review != nil)
            Divider()
        }
        Button("Settings…", action: desk.showSettings).disabled(desk.review != nil)
        Button(desk.paused ? "Resume" : "Pause privately") {
            if desk.paused { desk.resume() } else { desk.privacyPause() }
        }
        Button("Hide and mute", action: close)
        Divider()
        Button("Quit SkyDip") { NSApp.terminate(nil) }
    }

    private var holdButton: some View {
        HStack(spacing: 6) {
            Image(systemName: desk.compareVoice ? "ear" : "waveform")
                .font(.system(size: 12, weight: .medium))
            Text(held && desk.startingVoice ? "Connecting…" : held ? "Release" :
                desk.compareVoice ? "Hold to whisper" : "Hold to talk")
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(held ? Color.white : Color.primary)
        .padding(.horizontal, 13).frame(height: 33)
        .background(held ? SkyColor.solidBlue : SkyColor.inset, in: Capsule())
        .contentShape(Capsule()).fixedSize()
        .scaleEffect(held && !reduceMotion ? 0.97 : 1)
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.86), value: held)
        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
            if !held { held = true; typing = false; desk.listen(hold: true) }
        }.onEnded { _ in
            held = false
            desk.finishHold()
        })
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            if desk.pushing { desk.finishHold() } else { desk.listen(hold: true) }
        }
        .help(desk.holdShortcutAvailable ? "Hold here or press \(desk.holdShortcut.name). Release to finish." :
              "Hold while speaking. Release to finish.")
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let review = desk.review { approval(review) }
            else if let choice = desk.transcriptChoice {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("I heard two different requests").font(.headline)
                        Spacer()
                        CompanionTool("xmark", help: "Discard transcripts") {
                            desk.transcriptChoice = nil
                            desk.status = Desk.welcome
                        }
                    }
                    Button { desk.editTranscript(id: choice.id, secondary: false) } label: {
                        TranscriptRow(engine: "Apple", text: choice.apple, selectable: true, comparedTo: choice.second)
                    }.buttonStyle(.plain).disabled(choice.apple.isEmpty || !desk.prompt.isEmpty)
                        .keyboardShortcut("1", modifiers: .option).help("Edit the first version (⌥1)")
                    if let other = choice.second {
                        Divider()
                        Button { desk.editTranscript(id: choice.id, secondary: true) } label: {
                            TranscriptRow(engine: choice.engine.rawValue, text: other, selectable: true, comparedTo: choice.apple)
                        }.buttonStyle(.plain).disabled(!desk.prompt.isEmpty)
                            .keyboardShortcut("2", modifiers: .option).help("Edit the second version (⌥2)")
                    }
                    Text(desk.prompt.isEmpty ? desk.status : "Clear your draft to pick a transcript.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            else if let offer = desk.windowOffer {
                WindowPicker(desk: desk, offer: offer)
            }
            else {
                HStack(spacing: 7) {
                    if desk.working { ProgressView().controlSize(.small) }
                    else if desk.canContinue || desk.issue {
                        Image(systemName: desk.canContinue ? "pause.circle.fill" : "exclamationmark.circle")
                            .foregroundStyle(MSDesign.amber)
                    } else if desk.mayCollapse {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(MSDesign.emerald)
                    } else {
                        Image(systemName: desk.answer.isEmpty ? "waveform" : "text.bubble")
                            .foregroundStyle(MSDesign.indigoHi)
                    }
                    Text(verbatim: desk.outcomeTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(2)
                    if !desk.stepsDone.isEmpty && !desk.mayCollapse {
                        Text("·  \(desk.stepsDone.count) verified").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !desk.working && !desk.answer.isEmpty {
                        CompanionTool(copied ? "checkmark" : "doc.on.doc", help: copied ? "Copied" : "Copy answer") {
                            NSPasteboard.general.clearContents()
                            copied = NSPasteboard.general.setString(desk.answer, forType: .string)
                        }
                    }
                    if !desk.working && !desk.caption.isEmpty && !desk.canContinue {
                        CompanionTool("pencil", help: "Edit this request") {
                            if desk.listening { desk.mute() }
                            desk.prompt = desk.caption
                            typing = true
                        }
                    }
                    if desk.working && desk.activeProgress?.resumable == true {
                        Button("Pause") { desk.stop("Task paused.", preserve: true) }.controlSize(.small)
                    } else if !desk.working && !desk.canContinue {
                        CompanionTool("xmark", help: "Dismiss result") { activity = false; dismissed = true }
                    }
                }
                if !desk.caption.isEmpty && (!desk.mayCollapse || activity) {
                    Text(verbatim: desk.caption).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(desk.answer.isEmpty ? Color.primary : Color.secondary)
                        .lineLimit(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if !desk.answer.isEmpty {
                    ScrollView {
                        Text(verbatim: desk.answer).font(.system(size: 14)).lineSpacing(3)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 190).fixedSize(horizontal: false, vertical: true)
                }
                if activity {
                    if desk.stepsDone.isEmpty && desk.didVerifyInput {
                        Label(desk.status, systemImage: "checkmark.circle.fill").font(.callout)
                    } else if desk.stepsDone.isEmpty {
                        Text("No verified actions in this request.").foregroundStyle(.secondary).font(.callout)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 7) {
                                ForEach(Array(desk.stepsDone.enumerated()), id: \.offset) { row in
                                    Label(row.element, systemImage: "checkmark.circle.fill")
                                        .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxHeight: 145)
                    }
                }
                if !desk.sources.entries.isEmpty {
                    HStack {
                        Text("\(desk.sources.entries.count) selections in memory")
                        Spacer()
                        Button("Compare") { desk.run("Compare selections") }.disabled(desk.sources.entries.count < 2)
                        Button("Forget") { desk.run("Forget selections") }
                    }.font(.caption).buttonStyle(.link)
                }
                if !desk.fallbackReason.isEmpty {
                    Text(desk.fallbackReason).foregroundStyle(.secondary).font(.caption).lineLimit(2)
                }
                if showStatus {
                    footer
                }
            }
        }
        .onHover { hover = $0 }
        .onDisappear { hover = false }
        .padding(.horizontal, 20).padding(.top, desk.mayCollapse && !activity ? 9 : 17)
        .padding(.bottom, desk.mayCollapse && !activity ? 7 : 15)
        .frame(width: Self.width - 24, alignment: .leading)
    }

    private var showStatus: Bool {
        if desk.mayCollapse { return false }
        if desk.listening && !desk.working && !desk.issue && desk.drive && !desk.canContinue &&
            [Desk.welcome, "Listening", "Speak a command. Esc stops input."].contains(desk.status) { return false }
        if desk.working || desk.issue || desk.canContinue || !desk.drive || desk.answer.isEmpty { return true }
        return !["Response ready.", "Answer ready.", "On this Mac · Response ready."].contains(desk.status)
            && !desk.status.contains("Model response ·")
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(verbatim: !desk.drive && desk.status == Desk.welcome ?
                 "Enable control to use commands like “Open Chrome”." : desk.status)
                .font(.callout).foregroundStyle(.secondary)
                .textSelection(.enabled).lineLimit(4).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if desk.issue && desk.status.localizedCaseInsensitiveContains("microphone") {
                Button("Voice settings", action: desk.showVoiceSettings).controlSize(.small)
            } else if !desk.drive {
                Button("Set up", action: desk.showSettings).controlSize(.small).buttonStyle(.borderedProminent)
            } else if let suggestion = desk.suggestion {
                Button(suggestion, action: desk.acceptSuggestion).controlSize(.small).buttonStyle(.borderedProminent)
            } else if desk.canContinue && !desk.working {
                Button("Discard") { desk.stop("Task discarded.") }.controlSize(.small)
                Button("Continue") { desk.run("Continue task") }.controlSize(.small).buttonStyle(.borderedProminent)
            }
        }
    }

    private func approval(_ review: Review) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(review.title, systemImage: review.impact != nil ? "exclamationmark.triangle.fill" :
                  (review.note == nil ? "hand.raised" : "lock.shield"))
                .font(.headline)
                .foregroundStyle(review.impact == nil ? Color.primary : SkyColor.warning)
            if let note = review.note { Text(note).font(.callout).fixedSize(horizontal: false, vertical: true) }
            if let selection = review.reading {
                ReadingPicker(desk: desk, id: review.id, selection: selection)
            } else if let writing = review.writing {
                WritingEditor(desk: desk, id: review.id, writing: writing)
            } else if review.details.hasPrefix("Review the exact text below.") {
                Text("Includes your request and the text shown in the preview. Your audio stays on this Mac.")
                    .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                DisclosureGroup("Preview text", isExpanded: $details) {
                    ScrollView { Text(verbatim: review.details).font(.caption).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(height: 138)
                }.font(.callout)
            } else {
                ScrollView { Text(verbatim: review.details).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 175).fixedSize(horizontal: false, vertical: true)
            }
            if let crop = review.crop, let image = NSImage(data: crop) {
                Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 150)
                Toggle(review.note == nil ? "Include this window image" : "Include images from this window during the task",
                       isOn: $desk.includeCrop).font(.callout)
            }
            HStack {
                Button("Cancel") { desk.stop("Cancelled.") }.buttonStyle(SkyButton())
                Spacer()
                if let impact = review.impact {
                    Button(review.accept) {
                        desk.clickToConfirm(id: review.id, event: NSApp.currentEvent)
                    }.buttonStyle(SkyButton(fill: impact == .destructive ? Color(red: 0.77, green: 0.16, blue: 0.21) : SkyColor.solidBlue))
                        .help("Click once to confirm. Voice and keyboard shortcuts cannot approve this.")
                } else {
                    Button(review.accept) {
                        guard desk.review?.id == review.id, let event = NSApp.currentEvent,
                              [.leftMouseUp, .keyDown].contains(event.type),
                              event.cgEvent?.getIntegerValueField(.eventSourceUserData) != MiniSkydiveConstants.syntheticEventTag
                        else { return }
                        desk.resolve(true)
                    }.buttonStyle(SkyButton(fill: SkyColor.solidBlue)).keyboardShortcut(.return, modifiers: [.command])
                        .disabled(!review.canAccept)
                }
            }
        }
    }

    private func submit() {
        let text = desk.prompt
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        typing = false
        desk.run(text)
    }
}
