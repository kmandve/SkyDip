import AppKit
import ApplicationServices
import Foundation

/// Use Chrome's own profile picker. A web page imitating the picker, a
/// neighboring rename field and the "More actions" menu must never qualify.
enum ChromePicker {
    struct Card {
        let title: String
        let button: AXUIElement
        let group: AXUIElement
    }

    static func isPicker(_ url: URL?) -> Bool {
        guard let url, url.scheme == "chrome", url.host == "profile-picker",
              url.user == nil, url.password == nil, url.port == nil else { return false }
        return url.path.isEmpty || url.path == "/"
    }

    private static func webURL(_ value: AnyObject?) -> URL? {
        if let value = value as? URL { return value }
        if let value = value as? String { return URL(string: value) }
        return nil
    }

    static func cardName(_ title: String) -> String? {
        let lower = title.lowercased()
        guard lower.hasPrefix("open "), lower.hasSuffix(" profile"), title.count > 13 else { return nil }
        let name = String(title.dropFirst(5).dropLast(8)).trimmingCharacters(in: .whitespaces)
        return SkyDipInput.safeLabel(name) ? name : nil
    }

    private static func cards(in window: AXUIElement, permit: SkyDipPermit) -> (AXUIElement, [Card])? {
        let limit = 512
        let end = ProcessInfo.processInfo.systemUptime + 0.30
        var nodes: [(AXUIElement, AXUIElement?)] = [(window, nil)]
        var index = 0, root: AXUIElement?
        var cards = [Card]()
        while index < nodes.count {
            guard permit.active, ProcessInfo.processInfo.systemUptime < end else { return nil }
            let (node, inherited) = nodes[index]
            index += 1
            let data = AX.attributes(node, ["AXRole", "AXDOMIdentifier", "AXHidden", "AXEnabled", "AXTitle", "AXChildren"])
            guard let role = data["AXRole"] as? String else { return nil }
            if data["AXHidden"] as? Bool == true { continue }
            let id = data["AXDOMIdentifier"] as? String
            var container = inherited
            if role == "AXWebArea" {
                guard root == nil, isPicker(webURL(AX.value(node, "AXURL"))) else { return nil }
                root = node
                container = node
            } else if role == "AXGroup", id == "profileCardContainer", inherited != nil {
                container = node
            } else if role == "AXButton", id == "profileCardButton", let parent = inherited,
                      let root, !CFEqual(parent, root), data["AXEnabled"] as? Bool != false,
                      let title = data["AXTitle"] as? String, let name = cardName(title) {
                cards.append(Card(title: name, button: node, group: parent))
                continue
            }
            guard ["AXWindow", "AXGroup", "AXScrollArea", "AXSplitGroup", "AXWebArea", "AXList", "AXUnknown"].contains(role),
                  let kids = data["AXChildren"] as? [AnyObject] else { continue }
            guard nodes.count + kids.count <= limit else { return nil }
            for child in kids {
                guard let next = AX.element(child) else { return nil }
                nodes.append((next, container))
            }
        }
        guard let root, !cards.isEmpty else { return nil }
        return (root, cards)
    }

    static func select(_ profile: SkyDipProfile, owner: String, expected: SkyDipTarget,
                       window: AXUIElement, permit: SkyDipPermit) -> SkyDipResult {
        guard expected.bundleID == "com.google.Chrome" else { return .unavailable }
        let identity = SkyDipIdentity(name: owner)
        let application = AXUIElementCreateApplication(expected.pid)
        // The picker exists before its web view has finished populating.
        var visible: (AXUIElement, [Card])?
        var requested = false
        let ready = SkyDipDesktop.verify(permit, seconds: 4, message: "") {
            guard SkyDipDesktop.target(matching: expected.pid)?.sameIdentity(as: expected) == true else { return false }
            visible = cards(in: window, permit: permit)
            if visible == nil && !requested && permit.active {
                requested = true
                SkyDipInput.prepareBrowser(expected)
            }
            return visible != nil
        }
        guard permit.active else { return .stopped }
        guard ready.verified, let (root, cards) = visible else {
            return .init(.denied, "Show Chrome’s profile picker first, then say which profile to open.")
        }
        let selected: Card
        do {
            guard let index = try identity.index(for: profile, among: cards.map(\.title)) else {
                return .init(.denied, "No matching Chrome profile. Say the label on the tile or check your name in Settings.")
            }
            selected = cards[index]
        } catch { return .init(.denied, "More than one profile matches that name.") }
        let button = selected.button
        let point = AX.center(button, in: expected.bounds)
        guard let before = AX.value(application, "AXWindows") as? [AnyObject],
              before.contains(where: { CFEqual($0, window) }),
              isPicker(webURL(AX.value(root, "AXURL"))),
              AX.value(selected.group, "AXDOMIdentifier") as? String == "profileCardContainer",
              AX.value(button, "AXDOMIdentifier") as? String == "profileCardButton",
              AX.value(button, "AXRole") as? String == "AXButton",
              cardName(AX.value(button, "AXTitle") as? String ?? "") == selected.title,
              AX.inWindow(button, expected),
              SkyDipDesktop.target(matching: expected.pid)?.sameIdentity(as: expected) == true else { return .stale }
        var result = AXError.failure
        guard permit.issue(at: point, kind: .press, { result = AXUIElementPerformAction(button, kAXPressAction as CFString) })
        else { return .stopped }
        guard result == .success || result == .cannotComplete else { return .unconfirmed }
        return SkyDipDesktop.verify(permit, seconds: 5, message: "Opened \(selected.title).") {
            guard let current = SkyDipDesktop.target(matching: expected.pid), let active = current.window,
                  let after = AX.value(application, "AXWindows") as? [AnyObject],
                  !after.contains(where: { CFEqual($0, window) }), !before.contains(where: { CFEqual($0, active) }),
                  after.contains(where: { CFEqual($0, active) }) else { return false }
            return current.bundleID == expected.bundleID && AX.value(active, "AXSubrole") as? String == "AXStandardWindow"
        }
    }
}

extension SkyDipInput {
    /// Chromium can expose only window chrome until an accessibility
    /// client requests web content. This is scoped to the foreground app.
    /// Observe the actual elements to determine readiness. Some releases
    /// return a timeout even when the renderer has accepted the request.
    public static func prepareBrowser(_ target: SkyDipTarget) {
        guard ["com.google.Chrome", "com.google.Chrome.canary", "org.chromium.Chromium",
               "com.microsoft.edgemac", "com.brave.Browser"].contains(target.bundleID),
              let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier == target.pid, front.bundleIdentifier == target.bundleID,
              AXIsProcessTrusted() else { return }
        let app = AXUIElementCreateApplication(target.pid)
        let flag = "AXEnhancedUserInterface"
        guard AX.value(app, flag) as? Bool == false else { return }
        _ = AXUIElementSetAttributeValue(app, flag as CFString, kCFBooleanTrue)
    }
}
