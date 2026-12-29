import AppKit
import MiniSkydiveKit

/// On-demand directory of operable AX windows on all displays. A numbered
/// choice is bound to the original node, not the current front-to-back order.
struct WindowOffer: Identifiable {
    let id = UUID()
    let entries: [SkyDipWindow]
    let origin: SkyDipTarget?
    let pid: pid_t?
    let expires: TimeInterval
    var closeAfterChoice: SkyDipCommand? = nil
}

enum DesktopContext {
    static func requested(_ goal: String) -> Bool {
        let text = goal.lowercased()
        let terms = Set(text.split { !$0.isLetter })
        if !terms.isDisjoint(with: ["desktop", "windows", "window", "apps", "applications", "elsewhere",
                                    "across", "workspace", "switch", "screens", "displays"]) { return true }
        if terms.contains(where: { $0.count > 1 && SkyDipApplications.resolve(String($0)) != nil }) { return true }
        // A task may refer to a running app without using the word window.
        return !terms.isDisjoint(with: ["into", "from", "between", "copy", "move", "compare", "bring",
                                         "organize", "gather", "collect", "combine", "paste", "open", "find"])
    }

    static func named(_ row: SkyDipWindow, in goal: String) -> Bool {
        let words = goal.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        let app = row.app.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        if app.count >= 2 && (" " + words + " ").contains(" " + app + " ") { return true }
        let names = words.split(separator: " ")
        for word in names where SkyDipApplications.resolve(String(word)) == row.target.bundleID { return true }
        return false
    }

    /// A local model can use titles to resolve vague descriptions. Cloud
    /// review contains app names only, never a list of background document
    /// or tab titles. Repeated visible instances still have distinct IDs.
    static func labels(_ rows: [SkyDipWindow], local: Bool) -> [String] {
        rows.enumerated().map { offset, row in
            let label = local && !SkyVision.containsURL(row.name) ? row.name : row.app
            return "\(offset + 1) " + String(label.prefix(local ? 92 : 40))
        }
    }
}

extension Desk {
    func clearWindows() {
        windowExpiry?.cancel()
        windowExpiry = nil
        windowOffer = nil
    }

    func availableWindows(generation: UInt64, bundle: String? = nil) async -> [SkyDipWindow] {
        let rows = await input.windows(bundle: bundle, generation: generation)
        return rows.filter { !SkyVision.isExcluded($0.target.bundleID, exclusions: exclusions) }
    }

    func switchWindow(_ choice: SkyDipWindowChoice, scope: UUID, generation: UInt64, pid: pid_t?,
                      offer: WindowOffer? = nil) async throws -> String {
        guard drive, testSurface != nil || requireAccess() else { throw SkyError("Enable desktop control in Settings.") }
        let origin = await input.target()
        try guardCurrent(scope)
        guard origin == nil || origin?.pid == pid else { throw SkyDipBlock.changed }
        if let offer {
            guard offer.pid == pid, uptime < offer.expires, origin == offer.origin,
                  case .number(let i) = choice, i > 0, i <= offer.entries.count else { throw SkyDipBlock.changed }
            let row = offer.entries[i-1]
            if let action = offer.closeAfterChoice {
                return try await closeNamed(action, source: origin, scope: scope,
                                            generation: generation, pid: pid, choice: row)
            }
            return try await raise(row, from: origin, scope: scope, generation: generation, pid: pid)
        }
        var app: String?
        if case .other(let id) = choice { app = id }
        if case .appTitle(let id, _) = choice { app = id }
        let rows = await availableWindows(generation: generation, bundle: app)
        try guardCurrent(scope)
        guard !rows.isEmpty else { throw SkyError("No accessible windows. Check Accessibility or open an app.") }
        let matches = choice.choices(rows, from: origin)
        if choice != .list, matches.count == 1, let entry = matches.first {
            return try await raise(entry, from: origin, scope: scope, generation: generation, pid: pid)
        }
        showWindows(WindowOffer(entries: matches.isEmpty ? rows : matches, origin: origin, pid: pid, expires: uptime + 30))
        return matches.isEmpty ? "No exact match. Choose a window or say its number." :
            "Choose a window or say its number."
    }

    private func showWindows(_ list: WindowOffer) {
        clearWindows()
        windowOffer = list
        windowExpiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard let self, self.windowOffer?.id == list.id else { return }
            self.clearWindows()
            self.caption = ""
            self.status = Desk.welcome
        }
    }

    /// Never launch a new copy in order to close it, and never let a named
    /// close fall through to whatever happens to be in front.
    func closeNamed(_ action: SkyDipCommand, source: SkyDipTarget?, scope: UUID,
                    generation: UInt64, pid: pid_t?, choice: SkyDipWindow? = nil) async throws -> String {
        let bundle: String
        let quit: Bool
        switch action {
        case .closeWindow(let id?): bundle = id; quit = false
        case .quitApp(let id): bundle = id; quit = true
        default: throw SkyDipBlock.unauthorized
        }
        guard drive, testSurface != nil || requireAccess(), source == nil || source?.pid == pid,
              !SkyVision.isExcluded(bundle, exclusions: exclusions) else { throw SkyDipBlock.unauthorized }
        let row: SkyDipWindow
        if let choice { row = choice }
        else {
            let options = await availableWindows(generation: generation, bundle: bundle)
            try guardCurrent(scope)
            guard let first = options.first else {
                throw SkyError("No accessible window for that app. I left the current window alone.")
            }
            if options.count > 1 && (!quit || Set(options.map { $0.target.pid }).count > 1) {
                showWindows(WindowOffer(entries: options, origin: source, pid: pid, expires: uptime + 30,
                                        closeAfterChoice: action))
                return "Choose the window to review."
            }
            row = first
        }
        guard row.target.bundleID == bundle else { throw SkyDipBlock.changed }
        _ = try await raise(row, from: source, scope: scope, generation: generation, pid: pid)
        guard let current = await input.target(), current.sameIdentity(as: row.target),
              current.windowTitle == row.target.windowTitle else { throw SkyDipBlock.changed }
        let effect = quit ? "Quit \(row.app), including its other windows?" : "Close this \(row.app) window?"
        guard await ask(Review(title: effect, details: row.name, accept: quit ? "Quit app" : "Close window",
                               note: "This window was in the background. Check it before confirming.", impact: .change))
        else { throw CancellationError() }
        try guardCurrent(scope)
        guard await input.target() == current else { throw SkyDipBlock.changed }
        return try await perform(action, expected: current, scope: scope, generation: generation,
                                 pid: current.pid, confirmed: true)
    }

    func raise(_ row: SkyDipWindow, from source: SkyDipTarget?, scope: UUID, generation: UInt64,
               pid: pid_t?, inferred: Bool = false, goal: String = "") async throws -> String {
        try guardCurrent(scope)
        guard drive, generation == input.generation,
              !SkyVision.isExcluded(row.target.bundleID, exclusions: exclusions) else { throw SkyDipBlock.unauthorized }
        if inferred && (!direct || !DesktopContext.named(row, in: goal)) {
            guard await ask(Review(title: "Continue in \(row.app)?", details: row.name + "\n\n" + goal,
                                   accept: "Switch window")) else { throw CancellationError() }
            try guardCurrent(scope)
        }
        // Every move discards the old camera and provider grant before input.
        guard await input.target() == source,
              testSurface != nil || NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            throw SkyDipBlock.changed
        }
        try guardCurrent(scope)
        taskSharing = nil
        awareness.reset()
        let moved = await dispatchEffect(.raiseWindow(row.target), target: source, generation: generation)
        try guardCurrent(scope)
        guard moved.verified else { throw SkyError(moved.message) }
        guard let live = await input.target(), live.sameIdentity(as: row.target),
              live.windowTitle == row.target.windowTitle else { throw SkyDipBlock.changed }
        try guardCurrent(scope)
        didVerifyInput = true
        return moved.message
    }

    func taskWindows(_ job: SkyDipProgress, for goal: String, generation: UInt64) async -> [SkyDipWindow] {
        guard case .goal = job.current, DesktopContext.requested(goal) else { return [] }
        let items = await availableWindows(generation: generation)
        let choices = items.filter { !$0.target.sameIdentity(as: job.start) }
        // Keep the local model's observation bounded even with dozens of PDFs.
        let named = choices.filter { DesktopContext.named($0, in: goal) }
        if !named.isEmpty { return Array(named.prefix(10)) }
        let plausible = choices.filter { row in
            let tokens = Set(row.target.windowTitle.lowercased().split { !$0.isLetter }.filter { $0.count >= 4 })
            let words = goal.lowercased().split { !$0.isLetter }.filter { $0.count >= 4 }
            return !tokens.isDisjoint(with: words)
        }
        let explicit = goal.lowercased().split { !$0.isLetter }.contains {
            ["desktop", "windows", "window", "apps", "applications", "across", "switch", "elsewhere"].contains($0)
        }
        return Array((explicit ? choices : plausible).prefix(10))
    }
}
