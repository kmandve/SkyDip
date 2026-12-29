import AppKit
import Foundation
import MiniSkydiveKit

/// A grant follows one user request in one window. Changing apps, starting
/// over, editing the goal or changing accounts brings back the review.
struct TaskSharing {
    let scope: UUID
    let profile: UUID
    let target: SkyDipTarget
    let images: Bool
    let start: TimeInterval
    var alternativeIDs: [UUID] = []

    func allows(scope: UUID, profile: UUID, target: SkyDipTarget?, images: Bool, now: TimeInterval) -> Bool {
        guard let target, now >= start, now - start < SkyDipProgress.timeLimit,
              self.scope == scope, self.profile == profile, !images || self.images else { return false }
        return self.target.sameIdentity(as: target)
    }
}

struct ProviderCooldown {
    private var limits: [String: TimeInterval] = [:]
    mutating func record(_ route: Route, seconds: Int, now: TimeInterval) {
        guard route != .local, seconds > 0, now.isFinite else { return }
        limits[route.id] = max(limits[route.id] ?? 0, now + Double(seconds))
    }
    func remaining(_ route: Route, now: TimeInterval) -> Int {
        guard let limit = limits[route.id], now.isFinite, limit > now else { return 0 }
        return Int(min(ceil(limit - now), Double(Int32.max)))
    }
}

enum ReasoningEffort {
    static func select(_ goal: String, history: Int = 0) -> String {
        let text = " " + goal.lowercased() + " "
        if GoalEvidence.comparison(goal) || goal.count > 220 ||
            [" calculate ", " rank ", " budget ", " unless ", " optimize ", " eligible ",
             " difference ", " reconcile ", " diagnose ", " tradeoff", " reason "].contains(where: text.contains) {
            return "high"
        }
        if history > 0 || goal.count > 80 || [" then ", " and ", " each ", " all "].contains(where: text.contains) {
            return "low"
        }
        return "none"
    }
}

extension Captured {
    /// The exact window image will be visible in the review UI. Use the
    /// unmodified aspect ratio so normalized model coordinates stay valid.
    func windowJPEG() -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        for quality in [0.83, 0.65, 0.48] {
            if let data = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]),
               data.count <= 1_500_000 { return data }
        }
        return nil
    }
}

extension Desk {
    /// A cloud failure can fall back to the local model. A declined review,
    /// stale frame, provider change or cancellation must stop the request.
    func reasonWithModel(_ prompt: String, goal: String, history: Int = 0, target: SkyDipTarget?,
                         scope: UUID, frame: Captured?, actions: Set<SkyDipChoice.Action>? = nil,
                         answerOnly: AnswerRequest? = nil) async throws -> String {
        try guardCurrent(scope)
        let request = measuring?.id
        measuring?.record(.model)
        if allowsRemoteReasoning, route != .local, consent, cloudAccess?.route == route {
            let image = frame
            let jpeg: Data?
            let waiting = cooldown.remaining(route, now: uptime) > 0
            let wantsImage = images && shareWindow && route.permitsWindow && image != nil
            if wantsImage && !waiting {
                jpeg = await Task.detached(priority: .userInitiated) { image?.windowJPEG() }.value
            } else { jpeg = nil }
            try guardCurrent(scope)
            do {
                if waiting && wantsImage && taskSharing?.images == true {
                    throw SkyError("The image provider is busy. Keeping this window on your Mac.")
                }
                let response = try await remote(prompt, effort: ReasoningEffort.select(goal, history: history),
                                                target: target, scope: scope, crop: jpeg)
                // No coordinate can be used unless its exact reference frame was shared.
                if let choice = try? SkyDipChoice.decode(response), choice.action == .point && !sentImage {
                    throw SkyError("To point at that item, allow a window image or describe the control.")
                }
                if request == measuring?.id { measuring?.record(.decision) }
                return response
            } catch let error as SkyError {
                try guardCurrent(scope)
                guard localFallback, !sentImage || SkyVision.supportsVision else { throw error }
                cloudMessage = error.localizedDescription
                fallbackReason = error.localizedDescription
                status = "Using the on-device model…"
            }
        } else if allowsRemoteReasoning && route != .local {
            guard localFallback else {
                throw SkyError("Connect \(route.rawValue) in Settings → Reasoning or choose On this Mac.")
            }
            fallbackReason = "Connect \(route.rawValue) in Settings for cloud reasoning."
        }
        try guardCurrent(scope)
        if let target, await input.target() != target { throw SkyDipBlock.changed }
        let raw: String
        if let answerOnly {
            let result = try await SkyVision.local(prompt: answerOnly.prompt(), frame: frame, comparison: true)
            raw = try answerOnly.response(result)
        } else {
            raw = try await SkyVision.local(prompt: prompt, frame: frame, actions: actions ?? [.answer, .clarify])
        }
        try guardCurrent(scope)
        responseRoute = .local
        if !SkyVision.supportsVision, let choice = try? SkyDipChoice.decode(raw), choice.action == .point {
            throw SkyDipBlock.unauthorized
        }
        if request == measuring?.id { measuring?.record(.decision) }
        return raw
    }

    var allowsRemoteReasoning: Bool {
        !service.localOnly || (testSurface != nil && syntheticReason != nil)
    }

    private func alternatives(for primary: CloudAccess, allowed: Bool) -> [CloudAccess] {
        guard allowed else { return [] }
        var seen: Set<Route> = [.local, primary.route]
        return backups.filter { seen.insert($0.route).inserted }
    }

    /// One review names every eligible recipient. Only a conclusive 429
    /// before any generation, or its active cooldown, can advance the list.
    func remote(_ prompt: String, effort: String, target: SkyDipTarget?, scope: UUID,
                crop: Data? = nil, allowBackups: Bool = true) async throws -> String {
        try guardCurrent(scope)
        guard allowsRemoteReasoning else { throw SkyError(SkyDipPolicy.blocked) }
        guard consent, let primary = cloudAccess, primary.route == route, route != .local else {
            throw SkyError("Connect \(route.rawValue) in Settings → Reasoning or choose On this Mac.")
        }
        sentImage = false
        let options = alternatives(for: primary, allowed: allowBackups)
        let ids = options.map(\.id)
        let routes = [primary] + options
        let grant = taskSharing
        let covered = reviewPerTask && grant?.alternativeIDs == ids &&
            grant?.allows(scope: scope, profile: primary.id, target: target, images: false, now: uptime) == true
        let permitsImages = images && shareWindow && route.permitsWindow && crop != nil
        let onlyPrimary = permitsImages && covered && grant?.images == true
        let available = (onlyPrimary ? [primary] : routes).filter { cooldown.remaining($0.route, now: uptime) == 0 }
        guard let first = available.first else {
            let seconds = (onlyPrimary ? [primary] : routes).map { cooldown.remaining($0.route, now: uptime) }.min() ?? 1
            throw SkyError("The selected providers are busy. Try again in \(seconds) seconds.", retryAfter: seconds)
        }
        var sendPixels = false
        if covered {
            sendPixels = permitsImages && grant?.images == true
        } else {
            let task = target != nil && reviewPerTask && activeProgress != nil
            let recipients = options.map { $0.route.rawValue }.joined(separator: ", ")
            let backupNote = options.isEmpty ? "" :
                " If \(primary.route.rawValue) reaches its limit, text can go to \(recipients). Images stay with \(primary.route.rawValue)."
            let details = "Review the exact text below. No audio is sent." + backupNote + "\n\n" + prompt
            let explanation = task ? "Further observations of this window can be shared until this task stops or changes windows." : nil
            guard await ask(Review(title: "Share with \(first.route.rawValue) and DeepSeek?",
                                   details: details, accept: task ? "Share for this task" : "Share once",
                                   crop: permitsImages && first.id == primary.id ? crop : nil, note: explanation))
            else { throw CancellationError() }
            try guardCurrent(scope)
            sendPixels = permitsImages && includeCrop && first.id == primary.id
            includeCrop = false
            if task, let target {
                taskSharing = TaskSharing(scope: scope, profile: primary.id, target: target,
                                          images: sendPixels, start: uptime, alternativeIDs: ids)
            }
        }

        let attachment = sendPixels ? crop : nil
        func validate() async throws {
            try guardCurrent(scope)
            if let target {
                guard drive, !SkyVision.isExcluded(target.bundleID, exclusions: exclusions),
                      await input.target() == target else { throw SkyDipBlock.changed }
            }
            try guardCurrent(scope)
            guard allowsRemoteReasoning, route == primary.route, cloudAccess?.id == primary.id, consent,
                  alternatives(for: primary, allowed: allowBackups).map(\.id) == ids,
                  !sendPixels || (images && shareWindow && route.permitsWindow) else {
                throw SkyDipBlock.changed
            }
            if covered {
                guard let grant, taskSharing?.start == grant.start, reviewPerTask,
                      grant.allows(scope: scope, profile: primary.id, target: target, images: sendPixels, now: uptime)
                else { throw SkyDipBlock.changed }
            }
        }

        var limited: SkyError?
        for access in attachment == nil ? available : [primary] {
            let provider = access.route.id
            let profile: JSONObject = [
                "provider": provider, "consent": true, "dedicated_free": true,
                "auto_billing": false, "allow_images": attachment != nil,
                "api_key": access.key, "automatic_" + provider: true
            ]
            var packet: JSONObject = ["profile": profile, "prompt": prompt, "effort": effort, "confirmed": true]
            if let attachment { packet["jpeg"] = attachment.base64EncodedString() }
            try await validate()
            status = "Thinking with DeepSeek · \(access.route.rawValue)…"
            let reply: JSONObject
            do {
                if testSurface != nil, let syntheticReason { reply = try await syntheticReason(packet) }
                else { reply = try await service.call("reason", packet) }
            } catch let error as SkyError {
                try await validate()
                guard let seconds = error.retryAfter, seconds > 0 else { throw error }
                cooldown.record(access.route, seconds: seconds, now: uptime)
                limited = error
                continue
            }
            try await validate()
            guard let value = reply["answer"] as? String else { throw SkyDipBlock.invalid }
            sentImage = attachment != nil
            responseRoute = access.route
            if access.route == .vultr {
                spending = "Vultr Free · Text only"
            } else if let b = reply["budget"] as? [String: String] {
                spending = "\(access.route.rawValue) free credits remaining in SkyDip · $\(b["remaining"] ?? "—")"
            }
            return value
        }
        throw limited ?? SkyError("The selected providers are busy.")
    }
}
