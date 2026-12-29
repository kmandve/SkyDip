import AppKit
import MiniSkydiveKit
import SwiftUI

extension Route {
    var id: String { rawValue.lowercased() }
    var model: String {
        switch self {
        case .sail: return "deepseek-ai/DeepSeek-V4.1-Flash-1214"
        case .vercel: return "deepseek/deepseek-v4.1-flash-1214"
        case .local: return ""
        }
    }
    var keys: URL {
        URL(string: self == .sail ? "https://app.sailresearch.com/" :
            "https://vercel.com/d?title=AI+Gateway+API+Keys&to=%2F%5Bteam%5D%2F~%2Fai-gateway%2Fapi-keys")!
    }
}

/// A single-origin session capability. Never persist credentials in defaults,
/// telemetry or history. Billing consent is independent of the metadata check.
struct CloudAccess {
    static let account = "SkyDip"
    let id = UUID()
    let route: Route
    let key: String
    let balance: String

    static func validated(_ raw: String, for route: Route) throws -> String {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = key.utf8.allSatisfy { (33...126).contains($0) }
        switch route {
        case .sail where valid && (6...1024).contains(key.utf8.count) && !key.hasPrefix("vck_"): return key
        case .vercel where valid && (5...1024).contains(key.utf8.count) && key.hasPrefix("vck_"): return key
        case .vercel: throw SkyError("Use a Vercel AI Gateway key starting with vck_.")
        default: throw SkyError("Copy the API key from Sail and paste it here.")
        }
    }

    static func check(_ route: Route, _ raw: String,
                      read: (String, JSONObject) async throws -> JSONObject) async throws -> Self {
        let key = try validated(raw, for: route)
        let response = try await read(route.id + ".check", ["api_key": key])
        try Task.checkCancellation()
        guard response["model"] as? String == route.model, let balance = response["balance"] as? String,
              balance.range(of: #"^[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil,
              let amount = Decimal(string: balance, locale: Locale(identifier: "en_US_POSIX")),
              amount > 0, route == .sail || amount <= 5 else { throw SkyDipBlock.invalid }
        return Self(route: route, key: key, balance: balance)
    }
}

extension Desk {
    func pasteKey(from board: NSPasteboard) {
        guard route != .local, !paused, !working, cloudAccess == nil else { return }
        do {
            credential = try CloudAccess.validated(board.string(forType: .string) ?? "", for: route)
            cloudMessage = ""
        } catch { cloudMessage = error.localizedDescription }
    }

    func checkAccess() {
        guard route != .local, !paused, !working, review == nil else { return }
        mute()
        let selected = route
        let saved = credential.isEmpty
        let key = saved ? Credentials.get(selected.id, CloudAccess.account) : credential
        guard let key, !key.isEmpty else {
            cloudMessage = "No saved \(selected.rawValue) key found. Paste one above."
            return
        }
        consent = false
        cloudAccess = nil
        cloudMessage = ""
        spending = ""
        let scope = UUID()
        interaction = scope
        working = true
        checkingAccess = true
        status = "Checking \(selected.rawValue)…"
        task = Task {
            defer { if interaction == scope { working = false; checkingAccess = false; task = nil } }
            do {
                try guardCurrent(scope)
                let result = try await CloudAccess.check(selected, key) { method, payload in
                    try await self.service.call(method, payload)
                }
                try guardCurrent(scope)
                guard route == selected else { throw SkyDipBlock.changed }
                credential = ""
                cloudAccess = result
                cloudMessage = saved ? "Using the key saved on this Mac." : "Connected for this session."
                status = "Confirm free credits to use DeepSeek."
            } catch {
                guard interaction == scope else { return }
                cloudMessage = error.localizedDescription
                status = cloudMessage
            }
        }
    }
}

struct CloudSettings: View {
    @ObservedObject var desk: Desk

    var body: some View {
        Section {
            HStack {
                Text("DeepSeek V4.1 Flash").font(.headline)
                Spacer()
                Link("Get a key ↗", destination: desk.route.keys)
            }
            if let access = desk.cloudAccess, access.route == desk.route {
                Label("Connected  ·  $\(access.balance) available at last check", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                HStack {
                    Button("Save to Keychain") {
                        do {
                            try Credentials.save(access.key, provider: access.route.id, account: CloudAccess.account)
                            CloudEnrollment.remember(access, approved: desk.consent)
                            desk.cloudMessage = "Saved securely on this Mac."
                        } catch { desk.cloudMessage = error.localizedDescription }
                    }
                    Button("Change key", action: desk.resetProfile)
                    Spacer()
                    removeKey
                }.disabled(desk.working)
            } else {
                HStack {
                    SecureField("\(desk.route.rawValue) API key", text: $desk.credential)
                        .onSubmit { desk.checkAccess() }
                    Button("Paste") { desk.pasteKey(from: .general) }
                        .help("Paste a key from the clipboard")
                }.disabled(desk.working)
                HStack {
                    Button(desk.credential.isEmpty ? "Use saved key" : "Check access", action: desk.checkAccess)
                        .buttonStyle(.borderedProminent)
                    if desk.checkingAccess { ProgressView().controlSize(.small) }
                    Spacer()
                    removeKey
                }.disabled(desk.working)
                Text("Checks the model, rates and credit balance. No prompts or screen content are sent.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !desk.cloudMessage.isEmpty {
                Text(verbatim: desk.cloudMessage).font(.callout).textSelection(.enabled)
            }
        }
        if desk.cloudAccess?.route == desk.route {
            Section {
                Toggle("I use free credits only, with auto top-up and paid extras off.", isOn: $desk.consent)
                    .onChange(of: desk.consent) { enabled in
                        if !enabled { CloudEnrollment.clear(); desk.stop("Cloud disabled.") }
                        else {
                            if let access = desk.cloudAccess, Credentials.get(desk.route.id, CloudAccess.account) == access.key {
                                CloudEnrollment.remember(access, approved: true)
                            }
                            desk.status = "DeepSeek ready via \(desk.route.rawValue)."
                        }
                    }
                Text("SkyDip can use up to $4.50 in credits over 32 days. Review what you share before sending. Speech stays on your Mac.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Test with sample", action: desk.checkCloudProfile)
                        .disabled(!desk.consent || desk.working || desk.paused)
                    Text("A short test uses credit.").font(.caption)
                }
                Toggle("Review once per task in the same window", isOn: $desk.reviewPerTask)
                Toggle("Offer the current window image in reviews", isOn: $desk.shareWindow)
                    .disabled(!desk.images)
                Toggle("Use the on-device model if the service is unavailable", isOn: $desk.localFallback)
                if !desk.spending.isEmpty { Text(verbatim: desk.spending).font(.caption).textSelection(.enabled) }
            }
        }
    }

    private var removeKey: some View {
        Button("Remove saved key") {
            do {
                try Credentials.remove(desk.route.id, CloudAccess.account)
                CloudEnrollment.clear()
                desk.resetProfile()
                desk.cloudMessage = "Removed from this Mac."
            } catch { desk.cloudMessage = error.localizedDescription }
        }
    }
}
