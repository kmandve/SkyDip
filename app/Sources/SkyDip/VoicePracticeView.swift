import AppKit
import MiniSkydiveKit
import SwiftUI

struct VoicePracticeView: View {
    @ObservedObject var desk: Desk
    @ObservedObject var session: VoicePractice
    var standalone = false
    @State private var held = false
    @State private var agreed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(session.device, systemImage: "mic").lineLimit(1)
                    .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Button("Done") {
                    if standalone { NSApp.keyWindow?.close() } else { desk.endPractice() }
                }
            }
            Picker("Voice check", selection: $session.mode) {
                Text("Hold to talk").tag(VoicePractice.Mode.held)
                Text("Hands-free").tag(VoicePractice.Mode.handsFree)
                Text("Ambient").tag(VoicePractice.Mode.ambient)
            }.labelsHidden().pickerStyle(.segmented).disabled(session.active || session.unrated)
            if session.mode == .ambient {
                ambient
            } else {
                guided
            }
            Spacer(minLength: 0)
            HStack {
                Text(session.mode == .ambient ? "One hour per session" :
                    "\(session.rows.filter { $0.correct == .right }.count) of \(session.rows.count) understood")
                    .fontWeight(.medium).monospacedDigit()
                Spacer()
                Button("Save metrics", action: session.saveMetrics)
                    .disabled(session.active || (session.rows.isEmpty && session.observationSeconds == 0))
                    .help("Save ratings, counts and timing to Application Support/SkyDip/Reports.")
            }
            Text("Silent practice on this Mac. No desktop actions, cloud requests or recordings. Leaving clears unsaved results.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: session.unrated)
    }

    private var meter: some View {
        HStack(spacing: 3) {
            ForEach(0..<20, id: \.self) { index in
                Capsule()
                    .fill(session.ready && Double(index) < min(20, sqrt(Double(session.level)) * 25)
                          ? MSDesign.indigo : Color.secondary.opacity(0.16))
                    .frame(width: 4, height: 12)
            }
        }.accessibilityElement().accessibilityLabel("Microphone level")
            .accessibilityValue("\(Int(session.level * 100)) percent")
    }

    private var guided: some View {
        Group {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(session.unrated ? "You said" : "In your own words")
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    meter
                }
                Text(verbatim: session.preview.isEmpty ? session.goal : session.preview)
                    .font(.system(size: 19, weight: .medium)).lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                if let result = session.outcome {
                    Label(result.title, systemImage: "arrow.turn.down.right")
                        .foregroundStyle(MSDesign.indigoHi).lineLimit(2).font(.callout.weight(.medium))
                }
                Text(session.note.isEmpty ? "Try a whisper or a different way of asking." : session.note)
                    .font(.callout).foregroundStyle(.secondary).lineLimit(3)
            }.padding(18).frame(maxWidth: .infinity, minHeight: 130, alignment: .leading)
                .background(.background, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
            HStack {
                if session.unrated {
                    if session.outcome != nil {
                        Button("Understood") { session.rate(.right) }.buttonStyle(.borderedProminent)
                        Button("Misunderstood") { session.rate(.wrong) }
                    } else {
                        Button("Count as missed") { session.rate(.missed) }
                    }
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
            }.frame(height: 35)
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
        Text(session.finishing ? "Finishing…" : (held || session.active) ? "Release to check" : "Hold to speak")
            .fontWeight(.semibold).foregroundStyle(Color.white)
            .padding(.horizontal, 18).frame(height: 35)
            .background(MSDesign.indigo, in: Capsule())
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                if !held { held = true; session.start(hold: true, desk: desk) }
            }.onEnded { _ in held = false; session.releaseHold() })
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                if session.active { session.releaseHold() } else { session.start(hold: true, desk: desk) }
            }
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
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self, weak session] event in
            guard let self, let session, self.window.isKeyWindow else { return event }
            if event.keyCode == 53 { session.stop(); return nil }
            guard session.mode == .held, event.keyCode == 49, !session.unrated,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return event }
            if !event.isARepeat {
                if event.type == .keyDown { session.start(hold: true, desk: self.desk) }
                else { session.releaseHold() }
            }
            return nil
        }
    }
    func windowDidResignKey(_ notification: Notification) {
        if let session = desk.practice, session.mode != .ambient, session.ready { session.stop() }
    }
    func windowWillClose(_ notification: Notification) {
        desk.endPractice()
        if let monitor { NSEvent.removeMonitor(monitor) }
        NSApp.terminate(nil)
    }
}
