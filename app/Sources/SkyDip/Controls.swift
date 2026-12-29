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
    static let width: CGFloat = 560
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
    @Environment(\.accessibilityReduceTransparency) private var solid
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
        VStack(alignment: .center, spacing: 9) {
            if shouldShow {
                panel
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            bar
        }
        .padding(.horizontal, 12).padding(.vertical, 12)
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
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: shouldShow)
        .tint(MSDesign.indigo)
    }

    private var bar: some View {
        let phase = CompanionPhase(desk)
        return HStack(spacing: 8) {
            FloatingBarDragHandle(onMove: move).frame(width: 19, height: 40)
            Button {
                if desk.paused { desk.resume() }
                else if desk.listening { desk.mute(); desk.status = Desk.welcome }
                else { desk.listen() }
            } label: {
                CompanionVoicePill(active: desk.listening, speaking: desk.level > 0.06,
                    label: phase.label, level: Double(desk.level), color: phase.color)
            }.buttonStyle(.plain)
                .help(desk.paused ? "Resume SkyDip" : "Toggle continuous voice (⌃⌥⌘V)")
                .accessibilityLabel(desk.listening ? "Mute microphone" : (desk.paused ? "Resume" : "Start listening"))
                .disabled(desk.review != nil || desk.checkingAccess)
            if desk.paused {
                Text("Microphone and vision paused").font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 1)
                Button("Resume", action: desk.resume).buttonStyle(.borderedProminent).controlSize(.small)
            } else {
                TextField(desk.review != nil ? "Waiting for you…" : (desk.working ? "Correct or pause…" : "Ask SkyDip…"), text: $desk.prompt)
                    .font(.system(size: 13.5)).textFieldStyle(.plain).focused($typing)
                    .accessibilityLabel("Ask SkyDip")
                    .onSubmit { if hasText { submit() } }
                    .onChange(of: desk.prompt) { value in
                        if desk.working && !value.isEmpty { desk.stop("Editing request.", preserve: true) }
                        desk.prepareReasoning(value)
                    }
                    .disabled(desk.review != nil || desk.checkingAccess)
                if desk.working {
                    Button { desk.stop("Stopped.", preserve: true) } label: {
                        Label("Stop", systemImage: "stop.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white).padding(.horizontal, 11).frame(height: 30)
                            .background(MSDesign.rose, in: Capsule())
                    }.buttonStyle(.plain).help("Stop now (Esc)")
                } else if hasText {
                    Button(action: submit) {
                        Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white).frame(width: 30, height: 30)
                            .background(MSDesign.indigo, in: Circle())
                    }.buttonStyle(.plain).accessibilityLabel("Run request").help("Run request (Return)")
                } else if !desk.listening || held {
                    holdButton
                } else {
                    Text(desk.route == .local || !desk.consent ? "On device" : desk.route.rawValue)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                }
            }
            Rectangle().fill(.primary.opacity(0.14)).frame(width: 1, height: 18)
            HStack(spacing: 1) {
                if !desk.paused {
                    CompanionTool(desk.aloud ? "speaker.wave.2.fill" : "speaker.slash", active: desk.aloud,
                                  help: desk.aloud ? "Mute spoken replies" : "Read replies aloud") {
                        desk.aloud.toggle()
                        if !desk.aloud { desk.output.stop() }
                        desk.rememberPreferences()
                    }
                    if desk.drive && !desk.working && desk.review == nil {
                        CompanionTool("macwindow.on.rectangle", active: desk.windowOffer != nil, help: "Switch windows") {
                            if desk.windowOffer != nil { desk.clearWindows(); desk.caption = ""; desk.status = Desk.welcome }
                            else { typing = false; desk.run("Show windows") }
                        }.disabled(hasText)
                    }
                    CompanionTool("list.bullet.rectangle", active: activity, help: "Current task") { activity.toggle() }
                }
                CompanionTool("gearshape", help: "Settings (⌘,)", action: desk.showSettings)
                CompanionTool("minus", help: "Hide and mute (⌃⌥⌘S)", action: close)
            }
        }
        .companionCapsule(width: Self.width - 24, highlighted: desk.listening || typing || desk.working)
        .contextMenu {
            if desk.drive && !desk.paused && !desk.working {
                Button("Show windows") { desk.run("Show windows") }
            }
            Button("Settings…", action: desk.showSettings)
            Button(desk.paused ? "Resume" : "Pause microphone and vision") {
                if desk.paused { desk.resume() } else { desk.privacyPause() }
            }
            Divider()
            Button("Hide SkyDip", action: close)
            Button("Quit SkyDip") { NSApp.terminate(nil) }
        }
    }

    private var holdButton: some View {
        Text(held ? "Release" : "Hold to talk")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(held ? Color.white : MSDesign.adaptive(0x2441C7, 0xB0BCFF))
            .padding(.horizontal, 10).frame(height: 30)
            .background(held ? MSDesign.indigo : MSDesign.indigo.opacity(0.12), in: Capsule())
            .contentShape(Capsule()).fixedSize()
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                if !held { held = true; typing = false; desk.listen(hold: true) }
            }.onEnded { _ in
                held = false
                desk.finishHold()
            })
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { desk.listen() }
            .help(desk.holdShortcutAvailable ? "Hold here or press \(desk.holdShortcut.name). Release to run." :
                  "Hold while speaking. Release to run the command.")
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let review = desk.review { approval(review) }
            else if let choice = desk.transcriptChoice {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Check what I heard").font(.headline)
                        Spacer()
                        CompanionTool("xmark", help: "Discard transcripts") {
                            desk.transcriptChoice = nil
                            desk.status = Desk.welcome
                        }
                    }
                    Button { desk.editTranscript(id: choice.id, secondary: false) } label: {
                        TranscriptRow(engine: "Apple", text: choice.apple, selectable: true)
                    }.buttonStyle(.plain).disabled(choice.apple.isEmpty)
                    if let other = choice.parakeet {
                        Divider()
                        Button { desk.editTranscript(id: choice.id, secondary: true) } label: {
                            TranscriptRow(engine: "Parakeet", text: other, selectable: true)
                        }.buttonStyle(.plain)
                    }
                    Text(desk.status).font(.callout).foregroundStyle(.secondary)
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
        .padding(.horizontal, 18).padding(.vertical, desk.mayCollapse && !activity ? 7 : 14)
        .frame(width: Self.width - 42, alignment: .leading)
        .background(solid ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.regularMaterial),
                    in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 0.7))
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
                .foregroundStyle(review.impact == nil ? Color.primary : MSDesign.amber)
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
                Button("Cancel") { desk.stop("Cancelled.") }
                Spacer()
                if let impact = review.impact {
                    Button(review.accept) {
                        desk.clickToConfirm(id: review.id, event: NSApp.currentEvent)
                    }.buttonStyle(.borderedProminent)
                        .tint(impact == .destructive ? Color.red : MSDesign.indigo)
                        .help("Click once to confirm. Voice and keyboard shortcuts cannot approve this.")
                } else {
                    Button(review.accept) {
                        guard desk.review?.id == review.id, let event = NSApp.currentEvent,
                              [.leftMouseUp, .keyDown].contains(event.type),
                              event.cgEvent?.getIntegerValueField(.eventSourceUserData) != MiniSkydiveConstants.syntheticEventTag
                        else { return }
                        desk.resolve(true)
                    }.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: [.command])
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
