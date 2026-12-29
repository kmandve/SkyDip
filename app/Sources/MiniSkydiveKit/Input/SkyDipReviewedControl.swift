import AppKit
import ApplicationServices

package enum SkyDipReviewTarget: Sendable {
    case button(SkyDipCandidate)
    case finderTrash
    case menu(SkyDipMenuRequest)
}

/// A local AX action that cannot be decoded from a provider reply. The binding
/// expires, includes the exact live node and is consumed even on AX timeout.
public final class SkyDipReviewedControl: @unchecked Sendable, Equatable, CustomStringConvertible {
    public static func == (lhs: SkyDipReviewedControl, rhs: SkyDipReviewedControl) -> Bool { lhs === rhs }
    public var description: String { "Reviewed control" }

    let target: SkyDipTarget
    let generation: UInt64
    let choice: SkyDipReviewTarget
    package var menuPath: String? {
        if case .menu = choice { return fingerprint.prefix(2).joined(separator: "  ›  ") }
        return nil
    }
    let node: AXUIElement
    let fingerprint: [String]
    private let expiry: TimeInterval
    private weak var owner: SkyDipInput?
    private var spent = false // mutation only on the owner's serial input queue

    fileprivate init(_ owner: SkyDipInput, target: SkyDipTarget, generation: UInt64,
                     choice: SkyDipReviewTarget, node: AXUIElement, fingerprint: [String]) {
        self.owner = owner
        self.target = target
        self.generation = generation
        self.choice = choice
        self.node = node
        self.fingerprint = fingerprint
        expiry = ProcessInfo.processInfo.systemUptime + 45
    }

    func matches(_ target: SkyDipTarget?, _ permit: SkyDipPermit) -> Bool {
        owner === permit.owner && !spent && self.target == target && generation == permit.generation &&
            ProcessInfo.processInfo.systemUptime < expiry
    }

    func press(_ target: SkyDipTarget, permit: SkyDipPermit) -> SkyDipResult {
        let point: CGPoint?
        if case .button(let candidate) = choice { point = candidate.point } else { point = nil }
        guard matches(target, permit), let bound = Self.locate(choice, in: target),
              CFEqual(bound.0, node), bound.1 == fingerprint,
              SkyDipDesktop.target(matching: target.pid) == target, matches(target, permit) else { return .stale }
        spent = true
        var status = AXError.failure
        AXUIElementSetMessagingTimeout(node, 0.05)
        guard permit.issue(at: point, kind: .press, { status = AXUIElementPerformAction(node, kAXPressAction as CFString) }) else { return .stopped }
        // A disappearing control does not prove a transaction succeeded. The
        // app may also open its own confirmation sheet. Never retry this press.
        if status == .success {
            return .init(.unknown, "Pressed once. Check the app for its confirmation or result.")
        }
        return .unconfirmed
    }

    fileprivate static func locate(_ selection: SkyDipReviewTarget, in target: SkyDipTarget) -> (AXUIElement, [String])? {
        guard SkyDipControls.allows(target.bundleID), target.window != nil,
              SkyDipDesktop.target(matching: target.pid) == target else { return nil }
        let choice: SkyDipCandidate
        switch selection {
        case .finderTrash: return trashItem(target)
        case .menu(let request): return menuItem(request, target)
        case .button(let candidate): choice = candidate
        }
        guard choice.role == "AXButton", SkyDipImpact.classify(choice.label) != nil,
              SkyDipImpact.reviewable(choice.label), target.bounds.contains(choice.bounds),
              let hit = AX.hit(choice.point, target) else { return nil }
        var node = hit
        for _ in 0..<8 {
            guard AX.inWindow(node, target) else { return nil }
            let keys = ["AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXHelp", "AXIdentifier", "AXDOMIdentifier"]
            let data = AX.attributes(node, keys + ["AXEnabled", "AXHidden", "AXProtectedContent", "AXParent",
                                                   "AXPosition", "AXSize", "AXURL"])
            guard data["AXHidden"] as? Bool != true, data["AXProtectedContent"] as? Bool != true,
                  let role = data["AXRole"] as? String else { return nil }
            if ["AXStaticText", "AXImage", "AXGroup"].contains(role), let parent = AX.element(data["AXParent"]) {
                node = parent
                continue
            }
            let info = keys.map { data[$0] as? String ?? "" }
            var p = CGPoint.zero, size = CGSize.zero
            guard role == choice.role, data["AXEnabled"] as? Bool == true,
                  data["AXURL"] as? URL == nil, data["AXURL"] as? String == nil,
                  info.allSatisfy({ $0.isEmpty || SkyDipImpact.reviewable($0) }),
                  [info[2], info[3]].contains(where: { $0.utf8.elementsEqual(choice.label.utf8) }),
                  AX.read(data["AXPosition"], type: .cgPoint, into: &p),
                  AX.read(data["AXSize"], type: .cgSize, into: &size),
                  CGRect(origin: p, size: size) == choice.bounds else { return nil }
            return (node, info)
        }
        return nil
    }

    /// Inspect one level under the exact menu only. Do not traverse recent
    /// documents, services, Apple menu, arbitrary submenus or disabled items.
    private static func menuItem(_ request: SkyDipMenuRequest, _ target: SkyDipTarget) -> (AXUIElement, [String])? {
        let end = ProcessInfo.processInfo.systemUptime + 0.65
        guard let bar = AX.element(AX.value(AXUIElementCreateApplication(target.pid), "AXMenuBar")) else { return nil }
        func children(_ element: AXUIElement) -> [AXUIElement] {
            guard let values = AX.value(element, "AXChildren") as? [AnyObject], values.count <= 160 else { return [] }
            return values.compactMap { AX.element($0) }
        }
        let menus = children(bar).filter {
            ProcessInfo.processInfo.systemUptime < end &&
                (AX.value($0, "AXTitle") as? String)?.lowercased() == request.menu
        }
        guard menus.count == 1, let top = menus.first, let name = AX.value(top, "AXTitle") as? String,
              let menu = children(top).first, AX.value(menu, "AXRole") as? String == "AXMenu" else { return nil }
        var found: (AXUIElement, [String])?
        for item in children(menu) {
            guard ProcessInfo.processInfo.systemUptime < end else { return nil }
            let data = AX.attributes(item, ["AXRole", "AXTitle", "AXEnabled", "AXHidden", "AXChildren",
                                            "AXIdentifier", "AXHelp", "AXDescription", "AXMenuItemMarkChar"])
            guard data["AXRole"] as? String == "AXMenuItem", data["AXHidden"] as? Bool != true,
                  let candidate = data["AXTitle"] as? String, request.matches(candidate) else { continue }
            var owner = pid_t()
            guard found == nil, AXUIElementGetPid(item, &owner) == .success, owner == target.pid,
                  data["AXEnabled"] as? Bool == true, (data["AXChildren"] as? [AnyObject] ?? []).isEmpty else { return nil }
            let hints = ["AXIdentifier", "AXHelp", "AXDescription"].map { data[$0] as? String ?? "" }
            guard hints.allSatisfy({ value in
                if value.isEmpty { return true }
                guard SkyDipImpact.reviewable(value) else { return false }
                if let kind = SkyDipImpact.classify(value) { return kind == .change }
                return true
            }) else { return nil }
            found = (item, [name, candidate] + hints + [data["AXMenuItemMarkChar"] as? String ?? ""])
        }
        return found
    }

    /// Finder owns the destructive operation. No shell command, guessed
    /// keyboard shortcut, private Trash path or simulated final dialog click.
    private static func trashItem(_ target: SkyDipTarget) -> (AXUIElement, [String])? {
        guard target.bundleID == "com.apple.finder",
              let bar = AX.element(AX.value(AXUIElementCreateApplication(target.pid), "AXMenuBar")) else { return nil }
        func children(_ element: AXUIElement) -> [AXUIElement] {
            ((AX.value(element, "AXChildren") as? [AnyObject]) ?? []).prefix(80).compactMap { AX.element($0) }
        }
        guard let finderMenu = children(bar).first(where: { AX.value($0, "AXTitle") as? String == "Finder" }),
              let menu = children(finderMenu).first, AX.value(menu, "AXRole") as? String == "AXMenu" else { return nil }
        let matches = children(menu).compactMap { item -> (AXUIElement, [String])? in
            let attrs = AX.attributes(item, ["AXRole", "AXTitle", "AXEnabled", "AXHidden"])
            guard attrs["AXRole"] as? String == "AXMenuItem", attrs["AXEnabled"] as? Bool == true,
                  attrs["AXHidden"] as? Bool != true, let title = attrs["AXTitle"] as? String,
                  ["Empty Trash…", "Empty Trash...", "Empty Bin…", "Empty Bin..."].contains(title) else { return nil }
            return (item, [title])
        }
        return matches.count == 1 ? matches[0] : nil
    }
}

extension SkyDipInput {
    package func reviewedControl(_ candidate: SkyDipReviewTarget, target: SkyDipTarget,
                                 generation: UInt64) async -> SkyDipReviewedControl? {
        guard !Task.isCancelled, target.window != nil else { return nil }
        return await withCheckedContinuation { reply in
            queue.async {
                guard generation == self.generation, self.observe(target.pid) == target,
                      let pair = SkyDipReviewedControl.locate(candidate, in: target),
                      generation == self.generation else { return reply.resume(returning: nil) }
                reply.resume(returning: SkyDipReviewedControl(self, target: target, generation: generation,
                                                           choice: candidate, node: pair.0, fingerprint: pair.1))
            }
        }
    }
}
