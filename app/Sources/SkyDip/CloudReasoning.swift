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
        if route != .local, consent, cloudAccess?.route == route {
            let image = frame
            let jpeg: Data?
            if images && shareWindow && route.permitsWindow && image != nil {
                jpeg = await Task.detached(priority: .userInitiated) { image?.windowJPEG() }.value
            } else { jpeg = nil }
            try guardCurrent(scope)
            do {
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
        } else if route != .local {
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

    func remote(_ prompt: String, effort: String, target: SkyDipTarget?, scope: UUID, crop: Data? = nil) async throws -> String {
        try guardCurrent(scope)
        guard consent, let access = cloudAccess, access.route == route, route != .local else {
            throw SkyError("Connect \(route.rawValue) in Settings → Reasoning or choose On this Mac.")
        }
        sentImage = false
        let provider = route.id
        let waiting = cooldown.remaining(route, now: uptime)
        if waiting > 0 {
            throw SkyError("\(route.rawValue) is at its request limit. Try again in \(waiting) seconds.", retryAfter: waiting)
        }
        let permitsImages = images && shareWindow && route.permitsWindow && crop != nil
        let grant = taskSharing
        let covered = grant?.allows(scope: scope, profile: access.id, target: target,
                                    images: false, now: uptime) == true
        var sendPixels = false
        if covered && reviewPerTask {
            sendPixels = permitsImages && grant?.images == true
        } else {
            let task = target != nil && reviewPerTask && activeProgress != nil
            let details = "Review the exact text below. No audio is sent.\n\n" + prompt
            let explanation = task ? "Further observations of this window can be shared until this task stops or changes windows." : nil
            guard await ask(Review(title: "Share with \(route.rawValue) and DeepSeek?",
                                   details: details, accept: task ? "Share for this task" : "Share once",
                                   crop: permitsImages ? crop : nil, note: explanation)) else { throw CancellationError() }
            try guardCurrent(scope)
            sendPixels = permitsImages && includeCrop
            includeCrop = false
            if task, let target {
                taskSharing = TaskSharing(scope: scope, profile: access.id, target: target,
                                          images: sendPixels, start: uptime)
            }
        }
        guard route == access.route, cloudAccess?.id == access.id, consent else { throw SkyDipBlock.changed }
        if let target {
            guard drive, !SkyVision.isExcluded(target.bundleID, exclusions: exclusions),
                  await input.target() == target else { throw SkyDipBlock.changed }
        }
        try guardCurrent(scope)
        let attachment = sendPixels && images && shareWindow && route.permitsWindow ? crop : nil
        let profile: JSONObject = [
            "provider": provider, "consent": true, "dedicated_free": true,
            "auto_billing": false, "allow_images": attachment != nil,
            "api_key": access.key, "automatic_" + provider: true
        ]
        status = "Thinking with DeepSeek…"
        var packet: JSONObject = ["profile": profile, "prompt": prompt, "effort": effort, "confirmed": true]
        if let attachment { packet["jpeg"] = attachment.base64EncodedString() }
        let reply: JSONObject
        do {
            if testSurface != nil, let syntheticReason { reply = try await syntheticReason(packet) }
            else { reply = try await service.call("reason", packet) }
        } catch let error as SkyError {
            if let seconds = error.retryAfter { cooldown.record(access.route, seconds: seconds, now: uptime) }
            throw error
        }
        try guardCurrent(scope)
        sentImage = attachment != nil
        responseRoute = route
        if route == .vultr {
            spending = "Vultr Free · Text only"
        } else if let b = reply["budget"] as? [String: String] {
            spending = "Free credits remaining in SkyDip · $\(b["remaining"] ?? "—")"
        }
        guard let value = reply["answer"] as? String else { throw SkyDipBlock.invalid }
        return value
    }
}
