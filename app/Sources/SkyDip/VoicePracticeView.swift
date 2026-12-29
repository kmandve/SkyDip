import AppKit
import MiniSkydiveKit
import SwiftUI

struct VoicePracticeView: View {
    @ObservedObject var desk: Desk
    @ObservedObject var session: VoicePractice
    var standalone = false
    @State private var held = false
    @State private var agreed = false
    @State private var confirmingRestart = false
    @State private var confirmingDelete = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(session.device, systemImage: "mic").lineLimit(1)
                    .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    if session.rows.isEmpty && session.observationSeconds == 0 && session.samples.isEmpty {
                        restart()
                    } else {
                        confirmingRestart = true
                    }
                } label: {
                    Label("Restart", systemImage: "arrow.counterclockwise")
                }.help("Start over without changing any saved reports")
                    .disabled(session.active)
                    .confirmationDialog("Start a fresh voice check?", isPresented: $confirmingRestart) {
                        Button("Start over", role: .destructive) { restart() }
                        Button("Keep going", role: .cancel) {}
                    } message: { Text("This clears unsaved ratings and recordings. Saved files stay on your Mac.") }
                Button(standalone ? "Done" : "End check") {
                    if standalone { NSApp.keyWindow?.close() } else { desk.endPractice() }
                }.buttonStyle(SkyButton()).padding(.leading, 8)
            }.buttonStyle(.plain).font(.callout.weight(.medium))
            Picker("Voice check", selection: $session.mode) {
                Text("Hold to talk").tag(VoicePractice.Mode.held)
                Text("Hands-free").tag(VoicePractice.Mode.handsFree)
                Text("Ambient").tag(VoicePractice.Mode.ambient)
                Text("Samples").tag(VoicePractice.Mode.samples)
            }.labelsHidden().pickerStyle(.segmented).disabled(session.active || session.unrated)
            if session.mode == .samples {
                samples
            } else {
            if session.mode == .ambient {
                ambient
            } else {
                if let pair = session.pair { ballot(pair) }
                else { guided }
            }
            Spacer(minLength: 0)
            HStack {
                Text(summary)
                    .fontWeight(.medium).monospacedDigit()
                Spacer()
                Button("Save metrics", action: session.saveMetrics)
                    .disabled(session.active || (session.rows.isEmpty && session.observationSeconds == 0))
                    .buttonStyle(SkyButton())
                    .help("Save ratings, counts and timing to Application Support/SkyDip/Reports.")
            }
            Text("Practice stays on this Mac. Nothing runs or plays aloud. Only ratings and timing can be saved.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.9), value: session.unrated)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: session.mode)
        .onChange(of: session.active) { if !$0 { held = false } }
        .onChange(of: session.mode) { _ in agreed = false; held = false }
    }

    private func restart() {
        held = false
        agreed = false
        session.restart()
    }

    private var summary: String {
        if session.mode == .ambient { return "One hour per session" }
        let rows = session.rows.filter { $0.mode == session.mode }
        let pairs = rows.filter { $0.apple != nil }
        if !pairs.isEmpty {
            let a = pairs.filter { $0.apple == true }.count
            let p = pairs.compactMap(\.parakeet), q = pairs.compactMap(\.qwen)
            var labels = ["Apple \(a)/\(pairs.count)"]
            if !p.isEmpty { labels.append("Parakeet \(p.filter { $0 }.count)/\(p.count)") }
            if !q.isEmpty { labels.append("Qwen \(q.filter { $0 }.count)/\(q.count)") }
            return labels.joined(separator: "  ·  ")
        }
        if rows.isEmpty { return "Practice at your pace" }
        return "\(rows.filter { $0.correct == .right }.count) of \(rows.count) understood"
    }

    private func ballot(_ pair: SkyDipSpeechChoice) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Which got your words right?").font(.system(size: 17, weight: .semibold, design: .rounded))
            VStack(spacing: 10) {
                TranscriptRow(engine: "Apple", text: pair.apple, comparedTo: pair.second)
                Divider()
                TranscriptRow(engine: pair.engine.rawValue, text: pair.second, comparedTo: pair.apple)
            }.padding(16).background(SkyColor.inset, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
            HStack(spacing: 6) {
                Button("Apple") { session.vote(apple: true, other: false) }.disabled(pair.apple.isEmpty)
                Button(pair.engine.rawValue) { session.vote(apple: false, other: true) }.disabled(pair.second == nil)
                Button("Both") { session.vote(apple: true, other: true) }
                    .disabled(pair.second == nil || pair.apple.isEmpty)
                Button("Neither") { session.vote(apple: false, other: false) }
                Spacer(minLength: 1)
                Button("Try again", action: session.retry).buttonStyle(.plain).foregroundStyle(SkyColor.blue)
            }.buttonStyle(SkyButton(inset: 11))
        }
    }

    private var meter: some View {
        HStack(spacing: 3) {
            ForEach(0..<18, id: \.self) { index in
                Capsule()
                    .fill(session.ready && Double(index) < min(18, sqrt(Double(session.level)) * 24)
                          ? MSDesign.emerald : Color.secondary.opacity(0.16))
                    .frame(width: 3, height: index % 3 == 1 ? 14 : 9)
            }
        }.animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: session.level)
            .accessibilityElement().accessibilityLabel("Microphone level")
            .accessibilityValue("\(Int(session.level * 100)) percent")
    }

    private var guided: some View {
        Group {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(session.unrated ? (session.outcome == nil ? "Try once more" : "You said") :
                        session.ready ? "Listening" : "In your own words")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(session.ready ? MSDesign.emerald : Color.secondary)
                    Spacer()
                    meter
                }
                Text(verbatim: session.preview.isEmpty ? session.goal : session.preview)
                    .font(.system(size: 20, weight: .semibold, design: .rounded)).lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                if let result = session.outcome {
                    Label(result.title, systemImage: "arrow.turn.down.right")
                        .foregroundStyle(MSDesign.indigoHi).lineLimit(2).font(.callout.weight(.medium))
                }
                Text(session.note.isEmpty ? "Try a whisper or a different way of asking." :
                      session.note == "Listening" ? (session.mode == .held ? "Release when you’re done." : "Pause briefly when you’re done.") : session.note)
                    .font(.callout).foregroundStyle(.secondary).lineLimit(3)
            }.padding(21).frame(maxWidth: .infinity, minHeight: 143, alignment: .leading)
                .background(MSDesign.adaptive(0xEDF2FA, 0x2B2D33), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(session.ready ? MSDesign.emerald.opacity(0.55) : Color.primary.opacity(0.04), lineWidth: 1))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: session.ready)
            HStack {
                if session.unrated {
                    if session.outcome != nil {
                        Button("Understood") { session.rate(.right) }.buttonStyle(.borderedProminent)
                        Button("Misunderstood") { session.rate(.wrong) }
                    } else {
                        Button("Count as missed") { session.rate(.missed) }
                    }
                    Button("Try again", action: session.retry)
                        .help("Repeat this prompt. The retry is counted separately.")
                } else if session.mode == .held {
                    hold
                    if standalone {
                        Text("or hold Space").font(.callout).foregroundStyle(.secondary)
                    } else if desk.holdShortcutAvailable {
                        Text(desk.holdShortcut.name).font(.callout).foregroundStyle(.secondary)
                    }
                } else {
                    Button(session.active ? "Stop" : "Listen for one request") {
                        if session.active { session.stop() } else { session.start(hold: false, desk: desk) }
                    }.buttonStyle(.borderedProminent)
                }
                Spacer()
                if !session.active && !session.unrated { Button("Skip goal", action: session.skip) }
            }.buttonStyle(SkyButton()).frame(height: 35)
            HStack(spacing: 20) {
                if session.mode == .held {
                    Toggle("Quiet boost", isOn: $desk.quietSpeech)
                        .disabled(session.active || session.unrated)
                        .onChange(of: desk.quietSpeech) { _ in if !standalone { desk.rememberPreferences() } }
                }
                Toggle("Challenging speech", isOn: $session.challenge)
                    .help("Mark a whisper, background noise, a correction or an unusual name.")
            }.toggleStyle(.checkbox)
        }
    }

    private var hold: some View {
        Text(session.finishing ? "Finishing…" : session.active && !session.ready ? "Connecting…" :
             session.mode == .samples ? (session.active ? "Recording" : "Hold to record") :
             (held || session.active) ? "Release to check" : "Hold to speak")
            .fontWeight(.semibold).foregroundStyle(Color.white)
            .padding(.horizontal, 18).frame(height: 35)
            .background(session.ready ? SkyColor.green : SkyColor.solidBlue, in: Capsule())
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                if !held { held = true; session.start(hold: true, desk: desk) }
            }.onEnded { _ in held = false; session.releaseHold() })
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                if session.active { session.releaseHold() } else { session.start(hold: true, desk: desk) }
            }
    }

    private var samples: some View {
        let lines = VoiceSample.lines(name: desk.displayName)
        let index = session.samples.count
        let done = index >= lines.count
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Circle().fill(session.ready ? SkyColor.green : Color.secondary.opacity(0.4)).frame(width: 9, height: 9)
                Text(done ? "Set complete" : session.ready ? "Recording" :
                     session.active ? "Connecting…" : "Ready to record").font(.headline)
                Spacer()
                Text("\(index) of \(lines.count)").monospacedDigit().foregroundStyle(.secondary)
                meter
            }
            VStack(alignment: .leading, spacing: 12) {
                Text(done ? "Save your samples or retake the last line." : lines[index])
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                HStack {
                    if !done { hold }
                    if !done && standalone { Text("or hold Space").foregroundStyle(.secondary) }
                    Spacer()
                    Button("Retake last", action: session.retake).buttonStyle(.plain)
                        .disabled(session.active || index == 0)
                }.frame(height: 36)
            }.padding(17).background(SkyColor.inset, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            Text("Hold until you see green, read the line exactly, then release after the last word. Esc discards the current take.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            HStack {
                Text(session.active ? "" : session.note).font(.callout).lineLimit(2)
                Spacer()
                Button("Save samples", action: session.saveSamples).buttonStyle(SkyButton(fill: SkyColor.solidBlue))
                    .disabled(session.active || index == 0)
            }
            HStack {
                Text("Saved on this Mac · \(session.savedBatches) sets").foregroundStyle(.secondary)
                Spacer()
                Button("Delete recordings…") { confirmingDelete = true }.buttonStyle(.plain)
                    .disabled(session.active || (session.savedBatches == 0 && index == 0))
                    .confirmationDialog("Delete all SkyDip voice samples from this Mac?", isPresented: $confirmingDelete) {
                        Button("Delete recordings", role: .destructive) { session.deleteSamples() }
                    } message: { Text("This removes saved and unsaved recordings. Ratings are kept.") }
            }.font(.callout)
            Text("Only a hold records audio. Save keeps the clips and prompts locally. Done discards unsaved takes. Nothing is uploaded or executed.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.onAppear { session.updateBatches() }
    }

    private var ambient: some View {
        Group {
            Text("Check for accidental commands").font(.title3.weight(.semibold))
            Text("Let SkyDip listen while you work. It counts possible commands without showing or saving any speech. Leave this pane open. Stop at any time with Esc.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("\(session.observationSeconds / 60)m \(session.observationSeconds % 60)s")
                    .monospacedDigit()
                Spacer()
                Text("\(session.attempts) possible actions · \(session.protectedAttempts) sensitive · \(session.interpretations) other")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Toggle("Everyone within earshot agrees.", isOn: $agreed)
                .toggleStyle(.checkbox).disabled(session.active)
            HStack {
                Button(session.active ? "Stop listening" : "Start ambient check") {
                    if session.active { session.stop() }
                    else if agreed { session.start(hold: false, desk: desk) }
                    agreed = false
                }.buttonStyle(.borderedProminent).disabled(!agreed && !session.active)
                Spacer()
                meter
            }
            Text(session.note).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The guided runner has no background input monitors, app control, or
/// account restoration. Opening its window never starts the microphone.
@MainActor
final class VoicePracticeHost: NSObject, NSWindowDelegate {
    private let desk = Desk(input: SkyDipInput(observe: { nil }) { _, _, _ in
        .init(.denied, "Input is disabled during practice.")
    }, service: Service(localOnly: true))
    private let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 526, height: 510),
                                  styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    private var monitor: Any?

    func show() {
        desk.connect()
        desk.quietSpeech = UserDefaults.standard.object(forKey: "QuietVoiceBoost") as? Bool ?? true
        desk.holdShortcutAvailable = false
        desk.beginPractice()
        guard let session = desk.practice else { return }
        if CommandLine.arguments.contains("--samples") { session.mode = .samples }
        window.title = "SkyDip · Voice check"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.sharingType = .none
        window.contentView = NSHostingView(rootView:
            VoicePracticeView(desk: desk, session: session, standalone: true)
                .frame(width: 526, height: 510)
                .background(Color(nsColor: .windowBackgroundColor)).tint(MSDesign.indigo))
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification] {
            workspace.addObserver(self, selector: #selector(privacyStop), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(privacyStop),
            name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self, weak session] event in
            guard let self, let session, self.window.isKeyWindow else { return event }
            if event.keyCode == 53 && session.active { session.stop(); return nil }
            guard session.mode == .held || session.mode == .samples, event.keyCode == 49, !session.unrated,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return event }
            if !event.isARepeat {
                if event.type == .keyDown { session.start(hold: true, desk: self.desk) }
                else { session.releaseHold() }
            }
            return nil
        }
    }
    @objc private func privacyStop() {
        desk.practice?.stop()
        if desk.practice?.unrated == true { desk.practice?.retry() }
    }
    func windowDidResignKey(_ notification: Notification) {
        if let session = desk.practice, session.mode != .ambient, session.active { session.stop() }
    }
    func windowWillClose(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        desk.endPractice()
        if let monitor { NSEvent.removeMonitor(monitor) }
        NSApp.terminate(nil)
    }
}
