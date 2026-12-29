import Foundation
import MiniSkydiveKit
import SwiftUI

/// The Vercel API supplies a balance but cannot certify the absence of paid
/// billing. Keep account access, the owner's confirmation and the per-request
/// review independent. Keychain is used only on an explicit button press.
struct VercelAccess {
    static let account = "SkyDip"
    static let model = "deepseek/deepseek-v4.1-flash-1214"
    let key: String
    let balance: String

    static func check(_ key: String, read: (String, JSONObject) async throws -> JSONObject) async throws -> Self {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("vck_"), (5...1024).contains(trimmed.utf8.count),
              trimmed.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw SkyError("Use a Vercel AI Gateway key starting with vck_.")
        }
        let response = try await read("vercel.check", ["api_key": trimmed])
        try Task.checkCancellation()
        guard response["model"] as? String == model, let balance = response["balance"] as? String,
              balance.range(of: #"^[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil,
              let amount = Decimal(string: balance, locale: Locale(identifier: "en_US_POSIX")),
              amount > 0, amount <= 5 else { throw SkyDipBlock.invalid }
        return Self(key: trimmed, balance: balance)
    }
}

extension Desk {
    func forgetVercelAccess() {
        consent = false
        vercelAccess = nil
        vercelMessage = ""
        spending = "No cloud requests"
        service.stop()
    }

    func checkVercelAccess() {
        guard route == .vercel, !paused, !working, review == nil else { return }
        mute()
        let saved = credential.isEmpty
        let key = saved ? Credentials.get("vercel", VercelAccess.account) : credential
        forgetVercelAccess()
        guard let key, !key.isEmpty else {
            vercelMessage = "No saved AI Gateway key found. Paste one above."
            return
        }
        let scope = UUID()
        interaction = scope
        working = true
        status = "Checking Vercel access…"
        task = Task {
            defer { if interaction == scope { working = false; task = nil } }
            do {
                try guardCurrent(scope)
                let result = try await VercelAccess.check(key) { method, payload in
                    try await self.service.call(method, payload)
                }
                try guardCurrent(scope)
                guard route == .vercel else { throw SkyDipBlock.changed }
                credential = ""
                vercelAccess = result
                vercelMessage = saved ? "Using the saved key." : "Using this key for this session."
                status = "DeepSeek is available. Confirm the free tier in Reasoning."
            } catch {
                guard interaction == scope else { return }
                vercelMessage = error.localizedDescription
                status = vercelMessage
            }
        }
    }
}

struct VercelSettings: View {
    @ObservedObject var desk: Desk
    private static let keys = URL(string: "https://vercel.com/d?title=AI+Gateway+API+Keys&to=%2F%5Bteam%5D%2F~%2Fai-gateway%2Fapi-keys")!

    var body: some View {
        Section {
            HStack {
                Text("DeepSeek V4.1 Flash 1214").font(.headline)
                Spacer()
                Link("Get AI Gateway key ↗", destination: Self.keys)
            }
            if let access = desk.vercelAccess {
                Label("Access checked · $\(access.balance) balance at check", systemImage: "checkmark.circle")
                HStack {
                    Button("Save to Keychain") {
                        do {
                            try Credentials.save(access.key, provider: "vercel", account: VercelAccess.account)
                            desk.vercelMessage = "Saved on this Mac. Use the saved key next time."
                        } catch { desk.vercelMessage = error.localizedDescription }
                    }
                    Button("Change key") { desk.forgetVercelAccess() }
                    removeKey
                }.disabled(desk.working)
            } else {
                Text("Use a dedicated free team with auto top-up off. A payment method is required. Start with a $1 monthly key budget. Skip credit purchases.").font(.callout)
                SecureField("Paste AI Gateway key (vck_…)", text: $desk.credential)
                    .disabled(desk.working)
                    .onSubmit { desk.checkVercelAccess() }
                HStack {
                    Button(desk.credential.isEmpty ? "Check saved key" : "Check access", action: desk.checkVercelAccess)
                        .buttonStyle(.borderedProminent)
                    if desk.working { ProgressView().controlSize(.small) }
                    Spacer()
                    removeKey
                }.disabled(desk.working)
                Text("Checks the key, balance, model and rates. No prompt or screen data is sent.").font(.caption)
            }
            if !desk.vercelMessage.isEmpty {
                Text(verbatim: desk.vercelMessage).font(.callout).textSelection(.enabled)
            }
        }
        if desk.vercelAccess != nil {
            Section {
                Toggle("I verified this team uses only free credits, with no auto top-up, Token Pass, provider keys or paid extras.", isOn: $desk.consent)
                    .onChange(of: desk.consent) { enabled in if !enabled { desk.stop("Cloud disabled.") } }
                Text("SkyDip limits use to $4.50 over 32 days. Review each request. Vercel and its provider may retain shared text and optional images.").font(.caption)
                HStack {
                    Button("Test with sample", action: desk.checkCloudProfile)
                        .disabled(!desk.consent || desk.working || desk.paused)
                    Text("Review a fixed question in the bar. Uses credit.").font(.caption)
                }
                if desk.spending != "No cloud requests" {
                    Text(verbatim: desk.spending).font(.caption).textSelection(.enabled)
                }
            }
        }
    }

    private var removeKey: some View {
        Button("Remove saved key") {
            do {
                try Credentials.remove("vercel", VercelAccess.account)
                desk.credential = ""
                desk.forgetVercelAccess()
                desk.vercelMessage = "Removed from this Mac. Revoke the key in Vercel to disable it everywhere."
            } catch { desk.vercelMessage = error.localizedDescription }
        }
    }
}
