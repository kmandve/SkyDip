import Foundation
import MiniSkydiveKit

extension Desk {
    // This path has no window observer, audio, conversation, file or crop.
    private static let sampleQuestion = """
    Blue costs 18 and Green costs 12. Which costs less?
    Return only one JSON object {"action":"answer","text":"color name"}.
    """

    func checkCloudProfile() {
        guard !service.localOnly else { return }
        guard !paused, !working, review == nil, route != .local, consent else { return }
        mute()
        let scope = UUID()
        interaction = scope
        working = true
        status = "Review the sample in the floating bar."
        let name = route.rawValue
        task = Task {
            defer { if interaction == scope { working = false; task = nil } }
            do {
                try guardCurrent(scope)
                let raw = try await remote(Self.sampleQuestion, effort: "none", target: nil, scope: scope,
                                           allowBackups: false)
                try guardCurrent(scope)
                // Never display or execute a tool proposal from a connection test.
                let reply = try SkyDipChoice.decode(raw)
                guard reply.action == .answer,
                      reply.text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "green"
                else { throw SkyError("The provider replied but failed the sample check.") }
                status = "\(name) answered Green. Sample passed."
                cloudMessage = status
            } catch {
                if interaction == scope {
                    status = error.localizedDescription
                    cloudMessage = status
                }
            }
        }
    }

    // Cancel at the user review before any credential lookup or network operation.
    static func checkSampleIsolation() async throws {
        // Exercise the preview in isolation. Environment policy still
        // prevents any Keychain access and all service traffic.
        let desk = Desk(input: SkyDipInput(observe: { nil }) { _, _, _ in .init(.denied, "Unavailable") },
                        service: Service(localOnly: false))
        defer { desk.privacyPause() }
        desk.route = .sail
        desk.checkCloudProfile()
        guard !desk.working else { throw SkyDipBlock.invalid }
        desk.consent = true
        desk.cloudAccess = CloudAccess(route: .sail, key: "sk-synthetic", balance: "6")
        desk.caption = "private fixture"
        desk.answer = "private fixture"
        desk.rememberTurn("private fixture")
        desk.checkCloudProfile()
        for _ in 0..<100 where desk.review == nil { try await Task.sleep(for: .milliseconds(5)) }
        guard let review = desk.review, review.crop == nil,
              review.details == "Review the exact text below. No audio is sent.\n\n" + sampleQuestion
        else { throw SkyDipBlock.invalid }
        let running = desk.task
        desk.stop()
        await running?.value
        guard desk.review == nil, !desk.working, desk.spending == "No cloud requests" else {
            throw SkyDipBlock.invalid
        }
        print("Verified the sample preview and cancelled before credential lookup.")
    }
}
