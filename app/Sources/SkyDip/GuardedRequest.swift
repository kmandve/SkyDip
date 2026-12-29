import AppKit
import MiniSkydiveKit

/// Only explicit language from the current user is eligible. A menu item,
/// model reply, web page, hint or previous action cannot supply this request.
enum GuardedRequest: Equatable {
    case trash, button(String)

    static func parse(_ text: String) -> Self? {
        var name = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".!… "))
        guard name.count <= 160, !name.contains("?"), !name.contains("\n"),
              ![" then ", " and ", " or ", " if ", " unless ", " how ", " whether ", " not "]
                .contains(where: name.contains) else { return nil }
        if ["empty trash", "empty my trash", "empty the trash", "empty the bin", "empty trash on my mac"]
            .contains(name) { return .trash }
        var direct = false
        for prefix in ["click on ", "click ", "press ", "choose ", "select ", "tap "] where name.hasPrefix(prefix) {
            name.removeFirst(prefix.count)
            if name.hasPrefix("the ") { name.removeFirst(4) }
            if name.hasSuffix(" button") { name.removeLast(7) }
            direct = true
            break
        }
        guard let first = name.split(separator: " ").first,
              direct || SkyDipImpact.classify(String(first)) != nil,
              SkyDipImpact.classify(name) != nil, SkyDipImpact.reviewable(name) else { return nil }
        return .button(name)
    }
}

extension Desk {
    func reviewEffect(_ request: GuardedRequest, scope: UUID, generation: UInt64, pid: pid_t?) async throws -> String {
        guard drive, requireAccess() else { throw SkyError("Enable desktop control in Settings.") }
        let target: SkyDipTarget
        let label: String
        let impact: SkyDipImpact
        let item: SkyDipCandidate?
        var frame: Captured?
        switch request {
        case .trash:
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.finder" {
                _ = try await perform(.openApp("com.apple.finder"), expected: nil, scope: scope, generation: generation, pid: pid)
            }
            guard let finder = await input.target(), finder.bundleID == "com.apple.finder",
                  !SkyVision.isExcluded(finder.bundleID, exclusions: exclusions) else { throw SkyDipBlock.changed }
            target = finder
            impact = .destructive
            item = nil
            label = "Empty Trash"
        case .button(let name):
            guard let focused = await input.target(), focused.pid == pid,
                  !SkyVision.isExcluded(focused.bundleID, exclusions: exclusions) else { throw SkyDipBlock.changed }
            target = focused
            let view = try await observe(target)
            try guardCurrent(scope)
            let options = view.candidates.filter { $0.role == "AXButton" &&
                $0.label.trimmingCharacters(in: CharacterSet(charactersIn: ".… ")).caseInsensitiveCompare(name) == .orderedSame }
            guard options.count == 1, let found = options.first,
                  let effect = SkyDipImpact.classify(found.label), SkyDipImpact.reviewable(found.label) else {
                throw SkyError("I couldn’t identify a single “\(name)” button. Please use the app directly.")
            }
            label = found.label
            impact = effect
            item = found
            guard canReadImages else {
                throw SkyError("I need window images to check this action safely. Use the app directly or allow them in Privacy.")
            }
            frame = try await SkyVision.capture(target)
        }
        try guardCurrent(scope)
        guard let binding = await input.reviewedControl(item, target: target, generation: generation) else {
            throw SkyError("This action isn’t available for review. No button was pressed.")
        }
        try guardCurrent(scope)
        let warning: String
        if request == .trash {
            warning = "This affects everything in Finder’s Trash and can’t be undone. Check the contents first."
        } else {
            switch impact {
            case .destructive: warning = "This can remove data or undo changes. Check the selection in the app first."
            case .purchase: warning = "This may cost money. Check the amount, terms and destination in the app."
            case .external: warning = "This can share information with others. Check the destination and content first."
            case .settings: warning = "This may change access or settings. Check what the app is requesting."
            case .change: warning = "This changes the current item. Check the details first."
            }
        }
        let app = NSRunningApplication(processIdentifier: target.pid)?.localizedName ?? target.bundleID
        let detail = "\(app) · \(target.windowTitle)\n\n\(warning)"
        let approval = Review(title: "Allow “\(label)” once?", details: detail,
                              accept: "Confirm once", note: "Click to confirm. Voice cannot approve this.", impact: impact)
        let expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(40)) } catch { return }
            if self?.review?.id == approval.id { self?.stop("Confirmation expired. Nothing was pressed.") }
        }
        defer { expiry.cancel() }
        guard await ask(approval) else { throw CancellationError() }
        try guardCurrent(scope)
        guard drive, input.generation == generation, await input.target() == target,
              !SkyVision.isExcluded(target.bundleID, exclusions: exclusions) else { throw SkyDipBlock.changed }
        if let frame {
            guard canReadImages else { throw SkyDipBlock.changed }
            let now = try await SkyVision.capture(target)
            guard now.windowID == frame.windowID, now.source == frame.source,
                  now.image.width == frame.image.width, now.image.height == frame.image.height,
                  let a = now.image.dataProvider?.data, let b = frame.image.dataProvider?.data,
                  CFEqual(a, b) else { throw SkyError("The window changed. No button was pressed.") }
        }
        try guardCurrent(scope)
        let result = await input.execute(.reviewed(binding), target: target, generation: generation)
        try guardCurrent(scope)
        issue = !result.verified
        return result.message
    }
}
