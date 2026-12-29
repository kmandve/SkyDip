import AppKit
import ApplicationServices

extension SkyDipInput {
    /// Capture names, position and live element identity only on demand. The
    /// normal tab/voice path never walks the rest of the user's desktop.
    public func windows(bundle: String? = nil, generation: UInt64) async -> [SkyDipWindow] {
        guard generation == self.generation, !Task.isCancelled else { return [] }
        return await withCheckedContinuation { reply in
            queue.async {
                let rows = self.enumerateWindows(bundle) { self.generation == generation }
                reply.resume(returning: self.generation == generation ? rows : [])
            }
        }
    }
}

extension SkyDipDesktop {
    private static func permitsWindow(_ id: String) -> Bool {
        guard SkyDipControls.allows(id) else { return false }
        let excluded = UserDefaults.standard.string(forKey: "ExcludedApps") ?? ""
        return !excluded.split(separator: ",").contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(id) == .orderedSame
        }
    }

    private static func describe(_ node: AXUIElement, app: NSRunningApplication, id: String) -> SkyDipWindow? {
        var owner = pid_t()
        guard AXUIElementGetPid(node, &owner) == .success, owner == app.processIdentifier else { return nil }
        let info = AX.attributes(node, ["AXRole", "AXSubrole", "AXTitle", "AXPosition", "AXSize", "AXModal",
                                        "AXMinimized", "AXSheets", "AXProtectedContent"])
        var p = CGPoint.zero
        var size = CGSize.zero
        guard info["AXRole"] as? String == "AXWindow", info["AXModal"] as? Bool != true,
              info["AXProtectedContent"] as? Bool != true, (info["AXSheets"] as? [AnyObject] ?? []).isEmpty,
              !["AXDialog", "AXSystemDialog", "AXFloatingWindow", "AXSheet", "AXUnknown"]
                .contains(info["AXSubrole"] as? String ?? ""),
              AX.read(info["AXPosition"], type: .cgPoint, into: &p), AX.read(info["AXSize"], type: .cgSize, into: &size),
              p.x.isFinite, p.y.isFinite, size.width.isFinite, size.height.isFinite,
              size.width > 32, size.height > 32 else { return nil }
        let title = info["AXTitle"] as? String ?? ""
        guard title.utf8.count <= 4096, title.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let target = SkyDipTarget(pid: owner, bundleID: id, windowTitle: title,
                                  bounds: CGRect(origin: p, size: size), window: node)
        return .init(target: target, app: app.localizedName ?? id, minimized: info["AXMinimized"] as? Bool == true)
    }

    static func windows(bundle: String?, scopedPID: pid_t?, valid: () -> Bool) -> [SkyDipWindow] {
        guard valid(), AXIsProcessTrusted() else { return [] }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.85
        var order = [(pid_t, CGRect)]()
        // WindowServer contributes z-order only. Never use titles or images
        // from unrelated apps. AX supplies the actionable identity.
        if scopedPID == nil, let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                                   kCGNullWindowID) as? [[String: Any]] {
            for item in raw where item[kCGWindowLayer as String] as? Int == 0 {
                guard let pid = item[kCGWindowOwnerPID as String] as? Int32,
                      let box = item[kCGWindowBounds as String] as? [String: Any],
                      let rect = CGRect(dictionaryRepresentation: box as CFDictionary) else { continue }
                order.append((pid, rect))
            }
        }
        var apps = NSWorkspace.shared.runningApplications.filter { app in
            guard app.activationPolicy == .regular, !app.isTerminated, app.isFinishedLaunching,
                  scopedPID == nil || app.processIdentifier == scopedPID, let id = app.bundleIdentifier,
                  bundle == nil || id == bundle else { return false }
            return permitsWindow(id)
        }
        func rank(_ pid: pid_t) -> Int { order.firstIndex { $0.0 == pid } ?? order.count }
        apps.sort { rank($0.processIdentifier) < rank($1.processIdentifier) }
        var result = [(rank: Int, row: SkyDipWindow)]()
        for app in apps {
            guard valid(), ProcessInfo.processInfo.systemUptime < deadline else { break }
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            guard let id = app.bundleIdentifier, let nodes = AX.value(ax, "AXWindows") as? [AnyObject] else { continue }
            for element in nodes.prefix(80) {
                guard valid(), ProcessInfo.processInfo.systemUptime < deadline else { break }
                guard let node = AX.element(element), let row = describe(node, app: app, id: id) else { continue }
                let b = row.target.bounds
                let index = order.firstIndex { owner, rect in
                    owner == app.processIdentifier && abs(rect.minX - b.minX) < 3 && abs(rect.minY - b.minY) < 3 &&
                        abs(rect.width - b.width) < 3 && abs(rect.height - b.height) < 3
                } ?? (app.isHidden || row.minimized ? Int.max : order.count)
                result.append((index, row))
            }
        }
        return result.sorted { $0.rank < $1.rank }.prefix(80).map(\.row)
    }

    static func raise(_ destination: SkyDipTarget, from source: SkyDipTarget?, permit: SkyDipPermit) -> SkyDipResult {
        guard AXIsProcessTrusted(), let node = destination.window, permitsWindow(destination.bundleID),
              let app = NSRunningApplication(processIdentifier: destination.pid),
              app.activationPolicy == .regular, app.bundleIdentifier == destination.bundleID,
              !app.isTerminated, let current = describe(node, app: app, id: destination.bundleID),
              current.target == destination else { return .stale }
        if let source, target(matching: source.pid) != source { return .stale }
        if target(matching: destination.pid)?.sameIdentity(as: destination) == true {
            return .init(.verified, "Already in \(current.app).")
        }
        if current.minimized {
            guard AX.set(node, "AXMinimized", kCFBooleanFalse, permit: permit) else { return .unconfirmed }
        }
        if !app.isActive {
            guard permit.issue({ _ = app.activate(options: []) }) else { return .stopped }
        }
        AXUIElementSetMessagingTimeout(node, 0.05)
        guard permit.issue({ _ = AXUIElementPerformAction(node, kAXRaiseAction as CFString) }) else { return .stopped }
        if target(matching: destination.pid)?.sameIdentity(as: destination) != true {
            _ = AX.set(node, "AXMain", kCFBooleanTrue, permit: permit)
        }
        return verify(permit, seconds: 1.7, message: "Switched to \(current.app).") {
            guard let live = target(matching: destination.pid) else { return false }
            return live.sameIdentity(as: destination) && live.windowTitle == destination.windowTitle
        }
    }
}
