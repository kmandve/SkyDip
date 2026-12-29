import MiniSkydiveKit
import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct Companion: View {
    @ObservedObject var desk: Desk
    var close: () -> Void
    var resize: (CGFloat) -> Void
    @FocusState private var typing: Bool
    @State private var held = false
    @Environment(\.accessibilityReduceTransparency) var solid
    private func icon(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 22, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: desk.paused ? "pause.circle.fill" : "paperplane.fill")
                    .foregroundStyle(desk.paused ? Color.secondary : Color.accentColor)
                Text(desk.label).font(.system(size: 12, weight: .semibold))
                if desk.working && desk.review == nil { ProgressView().controlSize(.small) }
                if desk.screen { Image(systemName: "rectangle.dashed.badge.record").help("Reading the active window") }
                Spacer()
                if desk.direct {
                    Button { desk.direct = false; desk.stop("Direct control off.") } label: {
                        Label("Direct", systemImage: "cursorarrow.click.2").font(.caption.weight(.medium))
                    }.buttonStyle(.plain).foregroundStyle(Color.orange).help("Turn off direct control")
                }
                Text(desk.route == .local ? "Local" : desk.route.rawValue).font(.caption).foregroundStyle(.secondary)
                if !desk.paused {
                    icon("pause.fill", "Privacy pause", desk.privacyPause)
                }
                icon("slider.horizontal.3", "Settings and file tools", desk.showSettings)
                icon("minus", "Hide bar", close)
            }
            if desk.paused {
                HStack { Text(desk.status).font(.callout); Spacer()
                    Button("Resume", action: desk.resume)
                }
            } else if let review = desk.review {
                Text(review.title).font(.headline)
                ScrollView {
                    Text(verbatim: review.details).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 175)
                if let crop = review.crop, let image = NSImage(data: crop) {
                    Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 150)
                    Toggle("Also share this crop around the pointer", isOn: $desk.includeCrop)
                        .font(.callout)
                }
                HStack {
                    Button("Cancel") { desk.stop("Cancelled.") }
                    Spacer()
                    Button(review.accept) {
                        guard desk.review?.id == review.id,
                              let event = NSApp.currentEvent, event.type == .leftMouseUp,
                              event.cgEvent?.getIntegerValueField(.eventSourceUserData) != MiniSkydiveConstants.syntheticEventTag
                        else { return }
                        desk.resolve(true)
                    }.buttonStyle(.borderedProminent)
                }
            } else {
                HStack(spacing: 6) {
                    icon(desk.listening ? "mic.fill" : "mic.slash", desk.listening ? "Mute microphone" : "Start continuous voice") {
                        desk.listen()
                    }.foregroundStyle(desk.listening ? Color.accentColor : Color.secondary)
                    TextField("Ask SkyDip or say “next tab”", text: $desk.prompt)
                        .textFieldStyle(.plain).font(.system(size: 14))
                        .focused($typing).onSubmit { submit() }
                        .onChange(of: desk.prompt) { _ in
                            desk.prepareReasoning(desk.prompt)
                            if desk.working && !desk.prompt.isEmpty { desk.stop("Editing request.", preserve: true) }
                        }
                    if desk.listening {
                        Capsule().fill(Color.accentColor).frame(width: 4, height: 5 + 17 * CGFloat(min(1, max(0, desk.level))))
                    }
                    if desk.working {
                        if desk.activeProgress?.resumable == true {
                            Button("Pause") { desk.stop("Task paused.", preserve: true) }.controlSize(.small)
                        }
                        Button("Stop") { desk.stop() }.tint(.red).buttonStyle(.borderedProminent)
                    } else if desk.prompt.isEmpty {
                        Text(held ? "Release" : "Hold to talk")
                            .font(.caption.weight(.medium)).padding(.horizontal, 9).padding(.vertical, 6)
                            .background(Color.accentColor.opacity(held ? 0.23 : 0.10), in: Capsule())
                            .contentShape(Capsule())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                                if !held { held = true; desk.listen(hold: true) }
                            }.onEnded { _ in
                                held = false
                                if desk.pushing { desk.voice.finish() }
                            })
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { desk.listen() }
                    } else {
                        if desk.drive {
                            Button("Task") {
                                let goal = desk.prompt
                                typing = false
                                desk.run("Task " + goal)
                            }.help("Run a goal or a sequence across named apps").controlSize(.small)
                        }
                        icon("arrow.up.circle.fill", "Run request", submit).font(.title2).foregroundStyle(Color.accentColor)
                    }
                }.padding(.horizontal, 9).frame(height: 38)
                 .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
                if !desk.caption.isEmpty {
                    Text(verbatim: desk.caption).lineLimit(2).font(.callout).textSelection(.enabled)
                }
                if !desk.sources.entries.isEmpty {
                    HStack {
                        Text("\(desk.sources.entries.count) selections in memory").font(.caption)
                        Spacer()
                        Button("Compare") { desk.run("Compare selections") }
                            .disabled(desk.sources.entries.count < 2)
                        Button("Forget") { desk.run("Forget selections") }
                    }.buttonStyle(.link).font(.caption)
                }
                if !desk.stepsDone.isEmpty || desk.canContinue {
                    HStack {
                        Label("\(desk.stepsDone.count) verified", systemImage: "checkmark.circle")
                        Text(verbatim: desk.stepsDone.last ?? "").lineLimit(1).foregroundStyle(.secondary)
                        Spacer()
                        if desk.canContinue && !desk.working {
                            Button("Continue") { desk.run("Continue task") }.buttonStyle(.link)
                        }
                    }.font(.caption)
                }
                if desk.canContinue && !desk.working {
                    HStack {
                        Text(desk.checkpoint?.uncertain == true ? "Continue checks the result without repeating input." :
                            "Change the next step with “continue task …”").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Discard") { desk.stop("Task discarded.") }.buttonStyle(.link).font(.caption)
                    }
                }
                if !desk.answer.isEmpty {
                    ScrollView { Text(verbatim: desk.answer).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 170)
                }
                HStack {
                    Text(verbatim: desk.status).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                    Spacer()
                    if !desk.drive {
                        Button("Set up control", action: desk.showSettings).buttonStyle(.link).font(.caption)
                    }
                }
            }
        }.padding(.horizontal, 15).padding(.vertical, 12)
            .frame(width: 408).fixedSize(horizontal: false, vertical: true)
            .background(solid ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.regularMaterial),
                        in: RoundedRectangle(cornerRadius: 19))
            .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(.primary.opacity(0.12)))
            .background(GeometryReader { proxy in
                Color.clear.onAppear { resize(proxy.size.height) }
                    .onChange(of: proxy.size.height) { resize($0) }
            })
    }

    func submit() {
        let text = desk.prompt
        typing = false
        desk.run(text)
    }
}

struct OptionsView: View {
    @ObservedObject var desk: Desk
    @State private var keyMessage = ""
    @State private var access = AXIsProcessTrusted()
    @State private var capture = CGPreflightScreenCaptureAccess()
    @State private var audio = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized

    private func refreshPermissions() {
        access = AXIsProcessTrusted()
        capture = CGPreflightScreenCaptureAccess()
        audio = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }
    @State var tab: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "paperplane.circle.fill").font(.largeTitle).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading) {
                    Text("SkyDip").font(.title2.weight(.semibold))
                    Text(desk.paused ? "Privacy pause is active" : "Voice and shortcuts run on your Mac").foregroundStyle(.secondary)
                }
                Spacer()
                Button(desk.paused ? "Resume" : "Privacy pause") { if desk.paused { desk.resume() } else { desk.privacyPause() } }
            }
            TabView(selection: $tab) {
                general.tabItem { Label("General", systemImage: "slider.horizontal.3") }.tag(0)
                models.tabItem { Label("Reasoning", systemImage: "brain") }.tag(1)
                FilesView(desk: desk).tabItem { Label("Compare CSVs", systemImage: "tablecells") }.tag(2)
                MailboxView(desk: desk).tabItem { Label("Mail", systemImage: "envelope") }.tag(4)
                WorkbookView(desk: desk).tabItem { Label("Workbook", systemImage: "tablecells.badge.ellipsis") }.tag(3)
            }.disabled(desk.paused)
            HStack {
                Button("Quit SkyDip") { NSApp.terminate(nil) }
                Spacer()
                Button("Back to bar") { desk.closeMailbox(); NSApp.keyWindow?.orderOut(nil); NSApp.hide(nil); desk.showBar() }
            }
        }.padding(18).frame(width: 556, height: 538)
    }

    var general: some View {
        Form {
            Section {
                Toggle("Control the foreground app", isOn: $desk.drive)
                    .onChange(of: desk.drive) { enable in
                        if !enable { desk.direct = false }
                        desk.stop(enable ? "Control enabled." : "Control off.")
                        if enable && !AXIsProcessTrusted() {
                            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                            _ = AXIsProcessTrustedWithOptions(options)
                            desk.status = "Grant Accessibility in System Settings, then switch to the app you want to control."
                        }
                    }
                Text("Allow Accessibility, then focus a browser and say “next tab”. Press Esc to stop. Physical input takes over.").font(.caption)
                Toggle("Direct Control", isOn: $desk.direct)
                    .disabled(!desk.drive)
                    .onChange(of: desk.direct) { _ in desk.stop("Control mode changed.") }
                Text("Let tasks click and fill fields without reviewing each step. Unlabeled clicks can have unintended effects. Use trusted windows. Esc stops input.").font(.caption)
                Toggle("Use window images for visual requests", isOn: $desk.images)
                    .onChange(of: desk.images) { enable in
                        if enable && !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
                        if !enable { desk.stop("Window images disabled.") }
                    }
                Text("Sample the active window during speech and tasks. Requires Screen Recording. Sharing an image needs separate approval.").font(.caption)
                Toggle("Use the Mac’s language for dictation", isOn: $desk.useSystemDictation)
                    .disabled(desk.listening)
                Text("Uses installed on-device speech. Commands still use English.").font(.caption)
                Toggle("Read results aloud when the microphone is off", isOn: $desk.aloud)
            }
            Section("Permissions on this Mac") {
                LabeledContent("Accessibility", value: access ? "Allowed" : "Needed for control")
                LabeledContent("Screen Recording", value: capture ? "Allowed" : "Optional for images")
                LabeledContent("Microphone", value: audio ? "Allowed" : "Optional for voice")
                Button("Check again", action: refreshPermissions)
                Text("Manage access in System Settings → Privacy & Security. Reopen SkyDip after a change if needed.").font(.caption)
            }.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                refreshPermissions()
            }
            Section("Exclude apps by bundle ID") {
                TextField("Comma-separated IDs", text: $desk.exclusions)
                    .onChange(of: desk.exclusions) { _ in desk.stop("Exclusions changed.") }
                Text("Terminals, password managers and System Settings are excluded automatically.").font(.caption)
            }
            Section {
                Text("Try “switch to Safari then next tab”, “replace City with Denver” or “hover at 160, 240”. Use “then wait for Results” to check an outcome.").font(.callout)
            }
        }.formStyle(.grouped)
    }

    var models: some View {
        Form {
            Picker("Reasoning", selection: $desk.route) {
                ForEach(Route.allCases, id: \.self) { r in Text(r.rawValue).tag(r) }
            }.onChange(of: desk.route) { _ in desk.resetProfile(); keyMessage = "" }
            if desk.route == .local {
                Text("Uses Apple Intelligence when available. Shortcuts work independently. Speech and CSV files stay local.").font(.callout)
            } else if desk.route == .vercel {
                VercelSettings(desk: desk)
            } else {
                Text("DeepSeek V4.1 Flash 1214 · Review the exact text and optional crop each time. They can contain personal data. Providers may retain requests.").font(.caption)
                TextField("Dedicated free account ID", text: $desk.account)
                    .onChange(of: desk.account) { _ in desk.credential = ""; desk.consent = false; keyMessage = "" }
                SecureField("API key or leave empty for Keychain", text: $desk.credential)
                    .onChange(of: desk.credential) { _ in desk.consent = false }
                HStack {
                    Button("Save to Keychain") {
                        do {
                            try Credentials.save(desk.credential, provider: desk.route.rawValue.lowercased(), account: desk.account)
                            desk.credential = ""
                            keyMessage = "Saved on this Mac."
                        } catch { keyMessage = error.localizedDescription }
                    }.disabled(desk.account.isEmpty || desk.credential.isEmpty)
                    Button("Remove key") {
                        do {
                            try Credentials.remove(desk.route.rawValue.lowercased(), desk.account)
                            desk.credential = ""; desk.consent = false; desk.service.stop()
                            keyMessage = "Key removed."
                        } catch { keyMessage = error.localizedDescription }
                    }.disabled(desk.account.isEmpty)
                }
                if !keyMessage.isEmpty { Text(keyMessage).font(.caption) }
                TextField("Verified remaining free USD", text: $desk.allocation)
                    .onChange(of: desk.allocation) { _ in desk.consent = false }
                DatePicker("Free credits expire", selection: $desk.reset)
                    .onChange(of: desk.reset) { _ in desk.consent = false }
                Toggle("I verified this dedicated free-only account has no automatic billing, paid credits, extra fees or provider keys.", isOn: $desk.consent)
                    .onChange(of: desk.consent) { enabled in if !enabled { desk.stop("Cloud disabled.") } }
                if desk.route == .sail {
                    Text("Only enable for verified Sail Starter ASAP rates of $0.09 / $0.006 / $0.30 per million fresh / cached / output tokens.").font(.caption)
                }
                Button("Test with sample", action: desk.checkCloudProfile)
                    .disabled(!desk.consent || desk.working || desk.paused || desk.reset <= Date() ||
                              desk.account.isEmpty || desk.allocation.isEmpty)
                Text("Review a fixed price comparison in the floating bar. A test uses free credit.").font(.caption)
                Text(desk.spending).font(.caption).textSelection(.enabled)
            }
        }.formStyle(.grouped)
    }
}

struct FilesView: View {
    @ObservedObject var desk: Desk
    var body: some View {
        Form {
            Section("Local CSV files · UTF-8 · up to 2 MiB each") {
                Button(desk.invoices.billName) { pick(bills: true) }
                Text("Invoices need invoice_id, due_date, amount.").font(.caption)
                Button(desk.invoices.paymentName) { pick(bills: false) }
                Text("Payments need invoice_id, amount. Optional paid_date and payment_id.").font(.caption)
                TextField("As of (YYYY-MM-DD)", text: $desk.invoices.asOf)
                    .onChange(of: desk.invoices.asOf) { _ in desk.invoices.clearResult() }
                TextField("Due month (optional YYYY-MM)", text: $desk.invoices.month)
                    .onChange(of: desk.invoices.month) { _ in desk.invoices.clearResult() }
                TextField("Exclude IDs, comma separated", text: $desk.invoices.excluded)
                    .onChange(of: desk.invoices.excluded) { _ in desk.invoices.clearResult() }
                Text("Use trusted files. Formulas remain in the exported copy. Original files stay untouched.").font(.caption)
            }.disabled(desk.working)
            HStack {
                Button("Compare") { desk.previewCSV() }.disabled(desk.working || desk.invoices.bills == nil || desk.invoices.payments == nil)
                Button("Save new copy…", action: save).disabled(desk.invoices.output == nil || desk.working)
                Button("Clear") { desk.stop(); desk.invoices = InvoiceForm() }
            }
            Text(desk.invoices.summary).fontWeight(.medium)
            if !desk.invoices.details.isEmpty { Text(desk.invoices.details).font(.caption).textSelection(.enabled) }
        }.formStyle(.grouped)
    }
    func pick(bills: Bool) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, !desk.paused, let url = panel.url else { return }
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            guard let bytes = try handle.read(upToCount: 2_097_153), bytes.count <= 2_097_152,
                  let data = String(data: bytes, encoding: .utf8) else { throw SkyError("Use a UTF-8 CSV file up to 2 MiB.") }
            desk.invoices.clearResult()
            if bills { desk.invoices.bills = data; desk.invoices.billName = url.lastPathComponent }
            else { desk.invoices.payments = data; desk.invoices.paymentName = url.lastPathComponent }
        } catch { desk.invoices.summary = error.localizedDescription }
    }
    func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "SkyDip-reviewed.csv"
        guard panel.runModal() == .OK, !desk.paused, let csv = desk.invoices.output, let url = panel.url else { return }
        do {
            let data = Data(csv.utf8)
            try data.write(to: url, options: .withoutOverwriting)
            guard try Data(contentsOf: url) == data else { throw SkyError("Could not verify the saved copy.") }
            desk.invoices.summary = "Verified the saved copy."
        } catch { desk.invoices.summary = error.localizedDescription }
    }
}
