import AppKit
import ApplicationServices

extension SkyDipInput {
    public static func allowsObservation(in bundle: String) -> Bool { SkyDipControls.allows(bundle) }

    /// A conservative veto for labels, including alternative names on the live
    /// element. Passing this check alone does not grant permission to act.
    public static func safeLabel(_ label: String) -> Bool {
        guard label.utf8.count <= 640, label.count <= 160,
              !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              label.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil
        else { return false }
        let folded = label.trimmingCharacters(in: .whitespaces)
            .folding(options: [.widthInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        guard !folded.contains("://"), !folded.hasPrefix("/"), !folded.hasPrefix("~/") else { return false }
        // Inspect camelCase identifiers as well as ordinary, visible words.
        var words = ""
        for c in folded {
            if c.isUppercase && words.last?.isLowercase == true { words.append(" ") }
            words.append(c)
        }
        let tokens = words.lowercased().split(whereSeparator: { !$0.isLetter })
        // A record identifier is a navigation target. Preserve the veto on
        // "Order", "Order now" and "Place order" transactions.
        if tokens.first == "order", folded.range(of: #"(?i)^order\s+#?(?:[a-z]{1,8}-)?[0-9]{3,14}$"#,
                                                  options: .regularExpression) != nil { return true }
        if SkyDipImpact.classifyNormalized(tokens.joined(separator: " ")) != nil { return false }
        for index in tokens.indices {
            if SkyDipControls.blockedWords.contains(tokens[index]) { return false }
            var phrase = ""
            for word in tokens[index...].prefix(5) {
                phrase += word
                if SkyDipControls.blockedPhrases.contains(phrase) { return false }
            }
        }
        return true
    }

    /// Share the same label selection with observation and execution. In
    /// particular, never substitute the contents of an editor for its label.
    public static func controlLabel(_ node: AXUIElement) -> String? {
        // Retain an unsafe link's visible label to detect duplicates. Its
        // destination is still unbound, so it cannot be authorized or pressed.
        SkyDipControls.metadata(node, labelOnly: true)?.label
    }
}

enum SkyDipControls {
    static let fields: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox"]
    static let buttons: Set<String> = ["AXButton", "AXLink", "AXDisclosureTriangle", "AXPopUpButton"]
    static let pressable = buttons.union(["AXRow"])

    static let blockedWords: Set<Substring> = [
        "delete", "remove", "send", "publish", "post", "buy", "pay", "payment", "purchase", "subscribe",
        "transfer", "order", "confirm", "authorize", "allow", "install", "run", "submit", "approve",
        "share", "checkout", "erase", "trash", "discard", "execute", "download", "upload", "uninstall",
        "account", "accounts", "password", "passwords", "passphrase", "passcode", "passkey", "login",
        "logout", "username", "secret", "token", "credential", "credentials", "pin", "otp", "authentication",
        "security", "secure", "keychain", "wallet", "bank", "banking", "routing", "iban", "card", "cardholder",
        "credit", "debit", "cvc", "cvv", "ccv", "billing", "expiry", "expiration", "ssn", "unlock", "trust", "grant",
        "terminal", "console", "cmd", "command", "shell", "bash", "zsh", "sudo", "script", "scripts", "eval",
        "javascript", "automation", "passwd", "passcodes", "payments", "paypal", "venmo", "transaction",
        "url", "uri", "address", "omnibox", "omnibar", "location", "file", "files", "folder", "path",
        "save", "overwrite", "replace", "reset", "format", "quit", "close", "connect", "merge", "deploy",
        "unsubscribe", "reply", "forward", "resend", "mailto", "verify", "verification", "authenticate",
        "auth", "oauth", "sso", "mfa", "authenticator", "activate", "redeem", "accept", "recovery", "unenroll"
    ]
    static let blockedPhrases: Set<String> = [
        "signin", "signout", "signup", "login", "logout", "password", "passcode", "passkey", "onetimecode",
        "verificationcode", "securitycode", "apikey", "privatekey", "creditcard", "debitcard", "cardnumber",
        "paynow", "checkout", "placeorder", "wiretransfer", "socialsecurity", "twofactor", "addressbar",
        "urlbar", "webaddress", "websitename", "smartsearch", "applescript", "accesskey", "appleid",
        "confirmorder", "placebid", "bankaccount", "deleteaccount", "saveas", "filename", "username",
        "userid", "accesscode", "passwordfield", "passwordinput", "ccnumber", "cvvcode", "expdate",
        "loginid", "webauthn", "apikeyfield", "ccexp", "cccsc", "bankdetails",
        "magiclink", "twofa", "multifactor", "sendmail", "sendmessage", "replyall", "unsubscribe"
    ]

    static func allows(_ bundle: String) -> Bool {
        let id = bundle.lowercased()
        let excluded = ["terminal", "iterm", "warp", "ghostty", "alacritty", "wezterm", "kitty", "shell",
                        "password", "keychain", "authenticator", "bitwarden", "strongbox", "keepass", "lastpass",
                        "wallet", "systempreferences", "systemsettings", "securityagent", "loginwindow", "installer",
                        "scripteditor", "automator", "shortcuts", "screensharing", "chrome.remote", "remotedesktop"]
        return !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            id != Bundle.main.bundleIdentifier?.lowercased() && id != "io.github.kmandve.skydip" &&
            !excluded.contains(where: id.contains)
    }

    static func accepts(_ item: SkyDipCandidate, in target: SkyDipTarget?, roles: Set<String>) -> Bool {
        guard let target, target.pid > 0, roles.contains(item.role), SkyDipInput.safeLabel(item.label),
              item.role != "AXLink" || item.destination != nil,
              item.role != "AXRow" || item.mailRecord != nil,
              item.bounds.size.width > 0, item.bounds.size.height > 0,
              item.point.x.isFinite, item.point.y.isFinite else { return false }
        return target.bounds.contains(item.bounds)
    }

    private static let names = [
        "AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXTitleUIElement", "AXPlaceholderValue",
        "AXIdentifier", "AXDOMIdentifier", "AXHelp", "AXProtectedContent", "AXHidden", "AXEnabled",
        "AXPosition", "AXSize", "AXReadOnly", "AXEditable", "AXRoleDescription", "AXURL", "AXParent"
    ]
    struct Metadata {
        let role: String
        let label: String?
        let bounds: CGRect
        let parent: AXUIElement?
        let destination: SkyDipDestination?
    }

    /// Only ordinary web links. Never open a URL ourselves or dispatch a
    /// custom protocol, local file or credential-bearing address.
    static func safeLink(_ url: URL) -> Bool {
        guard ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.absoluteString.utf8.count <= 4096, url.user == nil, url.password == nil,
              let host = url.host, !host.isEmpty, host.utf8.count <= 253,
              (1...65535).contains(url.port ?? 443),
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ label in
                  (1...63).contains(label.count) && label.first != "-" && label.last != "-" &&
                  label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }), let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              parts.percentEncodedHost == host else { return false }
        // Veto encoded actions and embedded redirects in any component. The
        // browser still owns navigation. We only ever press the original node.
        for encoded in [host, parts.percentEncodedPath, parts.percentEncodedQuery,
                        parts.percentEncodedFragment].compactMap({ $0 }) {
            guard let component = encoded.removingPercentEncoding, !component.contains("://"),
                  !component.contains("\\"), !component.contains("%"),
                  component.split(whereSeparator: { "/?&=#".contains($0) })
                    .allSatisfy({ SkyDipInput.safeLabel(String($0)) }) else { return false }
        }
        return true
    }

    private static func staticLabel(_ title: AXUIElement, of node: AXUIElement) -> String? {
        var pid: pid_t = 0, owner: pid_t = 0
        guard AXUIElementGetPid(title, &pid) == .success, AXUIElementGetPid(node, &owner) == .success,
              pid == owner, AX.value(title, "AXRole") as? String == "AXStaticText" else { return nil }
        return AX.value(title, "AXValue") as? String
    }

    static func metadata(_ node: AXUIElement, labelOnly: Bool = false) -> Metadata? {
        let a = AX.attributes(node, names)
        guard let role = a["AXRole"] as? String, role != "AXSecureTextField",
              a["AXProtectedContent"] as? Bool != true,
              a["AXHidden"] as? Bool != true, a["AXEnabled"] as? Bool != false else { return nil }
        if fields.contains(role) || buttons.contains(role), a["AXEnabled"] as? Bool != true { return nil }
        let subrole = a["AXSubrole"] as? String ?? ""
        guard !["AXSecureTextField", "AXCloseButton", "AXMinimizeButton", "AXZoomButton",
                "AXFullScreenButton", "AXDefaultButton", "AXCancelButton"].contains(subrole) else { return nil }
        if fields.contains(role), a["AXReadOnly"] as? Bool == true || a["AXEditable"] as? Bool == false {
            return nil
        }
        var labels = ["AXTitle", "AXDescription"].compactMap { a[$0] as? String }
        if let title = AX.element(a["AXTitleUIElement"]), let text = staticLabel(title, of: node) {
            labels.append(text)
        }
        var destination: SkyDipDestination?
        if role == "AXLink" {
            let url = (a["AXURL"] as? URL) ?? (a["AXURL"] as? String).flatMap(URL.init(string:))
            destination = url.flatMap(SkyDipDestination.init)
            guard labelOnly || destination != nil else { return nil }
            // Some web engines expose the link text only on a static child.
            var children: CFArray?
            if AXUIElementCopyAttributeValues(node, "AXChildren" as CFString, 0, 2, &children) == .success,
               let items = children as? [AnyObject], items.count == 1, let child = AX.element(items[0]),
               let text = staticLabel(child, of: node) { labels.append(text) }
        }
        if let placeholder = a["AXPlaceholderValue"] as? String { labels.append(placeholder) }
        if role == "AXStaticText", let text = AX.value(node, "AXValue") as? String { labels.append(text) }
        let hints = ["AXIdentifier", "AXDOMIdentifier", "AXHelp", "AXSubrole", "AXRoleDescription"]
            .compactMap { a[$0] as? String }
        guard (labels + hints).allSatisfy({ $0.isEmpty || SkyDipInput.safeLabel($0) }) else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AX.read(a["AXPosition"], type: .cgPoint, into: &origin),
              AX.read(a["AXSize"], type: .cgSize, into: &size) else { return nil }
        return Metadata(role: role, label: labels.first { !$0.isEmpty },
                        bounds: CGRect(origin: origin, size: size), parent: AX.element(a["AXParent"]),
                        destination: destination)
    }

    /// Use only the supplied process for lookup. A label elsewhere in the
    /// window, even an identical one, cannot become a substitute target.
    static func locate(_ point: CGPoint, _ target: SkyDipTarget,
                        candidate: SkyDipCandidate? = nil) -> AXUIElement? {
        guard allows(target.bundleID), target.bounds.contains(point),
              SkyDipDesktop.target(matching: target.pid) == target else { return nil }
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.030)
        var result: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &result) == .success,
              let hit = result, AX.inWindow(hit, target) else { return nil }
        if candidate == nil {
            guard let front = AX.hit(point, target), CFEqual(front, hit) else { return nil }
        }
        var node = hit
        let until = ProcessInfo.processInfo.systemUptime + 0.15
        for _ in 0..<32 {
            guard ProcessInfo.processInfo.systemUptime < until, AX.inWindow(node, target),
                  let info = metadata(node), info.bounds.contains(point) else { return nil }
            if buttons.contains(info.role) || fields.contains(info.role) ||
                (candidate?.role == info.role && ["AXRow", "AXRadioButton", "AXCheckBox", "AXTab"].contains(info.role)) {
                // A point, OCR match or model hint has no reviewed destination.
                guard info.destination == candidate?.destination else { return nil }
                if let candidate {
                    guard info.role == candidate.role, info.bounds == candidate.bounds,
                          info.label?.utf8.elementsEqual(candidate.label.utf8) == true else { return nil }
                }
                if fields.contains(info.role), SkyDipCommand.browsers.contains(target.bundleID),
                   !inWebPage(node, target) { return nil }
                return node
            }
            if !["AXStaticText", "AXCell", "AXImage", "AXGroup", "AXUnknown"].contains(info.role) {
                return candidate == nil ? hit : nil
            }
            guard let parent = info.parent else { return nil }
            node = parent
        }
        return nil
    }

    /// In a browser an unlabeled toolbar editor can still be the URL bar.
    private static func inWebPage(_ node: AXUIElement, _ target: SkyDipTarget) -> Bool {
        var current = node
        let until = ProcessInfo.processInfo.systemUptime + 0.12
        for _ in 0..<32 {
            guard ProcessInfo.processInfo.systemUptime < until,
                  let parent = AX.element(AX.value(current, "AXParent")), AX.inWindow(parent, target),
                  let role = AX.value(parent, "AXRole") as? String else { return false }
            if role == "AXWebArea" {
                guard SkyDipCommand.browsers.contains(target.bundleID) else { return true }
                let raw = AX.value(parent, "AXURL")
                let url = (raw as? URL) ?? (raw as? String).flatMap(URL.init(string:))
                return ["https", "http"].contains(url?.scheme?.lowercased() ?? "")
            }
            if role == "AXWindow" || role == "AXToolbar" { return false }
            current = parent
        }
        return false
    }

    static func fill(_ item: SkyDipCandidate, _ text: String, _ target: SkyDipTarget,
                     _ permit: SkyDipPermit) -> SkyDipResult {
        write(item, text, target, permit, replacing: nil)
    }

    static func replace(_ snapshot: SkyDipFieldSnapshot, _ text: String, _ target: SkyDipTarget,
                        _ permit: SkyDipPermit) -> SkyDipResult {
        guard snapshot.accepts(text, in: target) else { return .unavailable }
        return write(snapshot.item, text, target, permit, replacing: snapshot)
    }

    private static func write(_ item: SkyDipCandidate, _ text: String, _ target: SkyDipTarget,
                              _ permit: SkyDipPermit, replacing snapshot: SkyDipFieldSnapshot?) -> SkyDipResult {
        guard let field = locate(item.point, target, candidate: item) else { return .stale }
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(field, "AXValue" as CFString, &settable) == .success,
              settable.boolValue, let current = AX.value(field, "AXValue") as? String else { return .unavailable }
        if let snapshot, !snapshot.matches(field, current) { return .stale }
        if current.utf8.elementsEqual(text.utf8) { return SkyDipResult(.verified, "Field already matches.") }
        guard snapshot != nil || current.isEmpty else {
            return SkyDipResult(.denied, "Use Replace to review a change to an existing field.")
        }
        // WebKit can accept an AXValue write without applying it to a blurred editor.
        if inWebPage(field, target), AX.value(field, "AXFocused") as? Bool != true {
            guard let fresh = locate(item.point, target, candidate: item), CFEqual(field, fresh) else { return .stale }
            guard AX.set(field, "AXFocused", kCFBooleanTrue, permit: permit, at: item.point, kind: .focus) else { return .unconfirmed }
            let focused = SkyDipDesktop.verify(permit, message: "") {
                AX.value(field, "AXFocused") as? Bool == true
            }
            guard focused.verified else { return focused }
        }
        // Focusing a web input can trigger scripts that replace the element
        // or change its value. A previous review does not cover those changes.
        guard let fresh = locate(item.point, target, candidate: item), CFEqual(field, fresh),
              let existing = AX.value(fresh, "AXValue") as? String,
              current.utf8.elementsEqual(existing.utf8) else { return .stale }
        if let snapshot, !snapshot.matches(fresh, existing) { return .stale }
        guard AX.set(field, "AXValue", text as CFString, permit: permit, at: item.point) else { return .unconfirmed }
        return SkyDipDesktop.verify(permit, message: "Field text verified.") {
            guard let now = locate(item.point, target, candidate: item), CFEqual(field, now),
                  let value = AX.value(now, "AXValue") as? String else { return false }
            return value.utf8.elementsEqual(text.utf8)
        }
    }

    static func press(_ item: SkyDipCandidate, _ target: SkyDipTarget, _ permit: SkyDipPermit) -> SkyDipResult {
        guard let node = locate(item.point, target, candidate: item) else { return .stale }
        if item.role == "AXRow" {
            var settable = DarwinBoolean(false)
            if AXUIElementIsAttributeSettable(node, "AXSelected" as CFString, &settable) == .success,
               settable.boolValue {
                guard AX.value(node, "AXSelected") as? Bool == false,
                      let fresh = locate(item.point, target, candidate: item), CFEqual(node, fresh)
                else { return .stale }
                guard AX.set(node, "AXSelected", kCFBooleanTrue, permit: permit, at: item.point, kind: .select) else { return .unconfirmed }
                return SkyDipDesktop.verify(permit, message: "Selection verified.") {
                    SkyDipDesktop.target(matching: target.pid)?.sameWindow(as: target) == true &&
                        AX.inWindow(node, target) && AX.value(node, "AXSelected") as? Bool == true
                }
            }
        }
        var actions: CFArray?
        guard AXUIElementCopyActionNames(node, &actions) == .success,
              (actions as? [String])?.contains("AXPress") == true else { return .unavailable }
        let before = Evidence(node, destination: item.destination, target: target)
        guard let fresh = locate(item.point, target, candidate: item), CFEqual(node, fresh) else { return .stale }
        var status = AXError.failure
        guard permit.issue(at: item.point, kind: .press, { status = AXUIElementPerformAction(node, "AXPress" as CFString) }) else { return .stopped }
        // A timed-out AX request may already have taken effect. Only observe.
        guard status == .success || status == .cannotComplete else { return .unconfirmed }
        return before.verify(node, target, permit)
    }

    /// Focus is a sufficient postcondition only for an explicit editor focus.
    /// Bind both the preflight and the readback to the same live field. No
    /// character, click, selection change or clipboard operation is sent.
    static func focus(_ item: SkyDipCandidate, _ target: SkyDipTarget, _ permit: SkyDipPermit) -> SkyDipResult {
        guard accepts(item, in: target, roles: fields),
              let field = locate(item.point, target, candidate: item),
              SkyDipDesktop.target(matching: target.pid) == target else { return .stale }
        func exactFocus() -> Bool {
            guard let editor = AX.focused(target), CFEqual(editor, field),
                  let current = locate(item.point, target, candidate: item), CFEqual(current, field),
                  SkyDipDesktop.target(matching: target.pid) == target else { return false }
            return true
        }
        if exactFocus() { return .init(.verified, "Focused \(item.label).") }
        guard let current = locate(item.point, target, candidate: item), CFEqual(current, field),
              SkyDipDesktop.target(matching: target.pid) == target else { return .stale }
        _ = AX.set(field, "AXFocused", kCFBooleanTrue, permit: permit, at: item.point, kind: .focus)
        return SkyDipDesktop.verify(permit, seconds: 0.35, message: "Focused \(item.label).", matches: exactFocus)
    }

    static func tap(_ point: CGPoint, _ label: String, _ target: SkyDipTarget,
                    _ permit: SkyDipPermit) -> SkyDipResult {
        guard SkyDipInput.safeLabel(label), let node = locate(point, target) else { return .stale }
        let before = Evidence(node)
        let screen = CGPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y)
        let number = NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0)
        guard number > 0 else { return .stale }
        // PID posting bypasses WindowServer hit routing. Supply the window
        // number and encode its top-left-relative Quartz point in AppKit's
        // bottom-up coordinate system. Assigning CGEvent.location after
        // conversion discards the recipient's window-relative coordinates.
        let local = CGPoint(x: point.x - target.bounds.minX, y: screen.y + target.bounds.minY)
        func event(_ type: NSEvent.EventType) -> CGEvent? {
            NSEvent.mouseEvent(with: type, location: local, modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number,
                               context: nil, eventNumber: 1, clickCount: 1,
                               pressure: type == .leftMouseDown ? 1 : 0)?.cgEvent
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return .unavailable }
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(number))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(number))
            event.setIntegerValueField(.eventSourceUserData, value: MiniSkydiveConstants.syntheticEventTag)
        }
        guard let fresh = locate(point, target), CFEqual(node, fresh),
              NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0) == number else { return .stale }
        // Cancellation cannot strand a button down or redirect the up event.
        guard permit.issue(at: point, kind: .press, {
            down.postToPid(target.pid)
            up.postToPid(target.pid)
        }) else { return .stopped }
        return before.verify(node, target, permit)
    }

    /// Only a change on the activated control or arrival at the exact
    /// reviewed link can establish success. Focus, window title, disabling
    /// during loading and a disappeared element are all inconclusive.
    struct Evidence {
        private let destination: SkyDipDestination?
        private let document: String?
        private let role: String?
        private let state: [String: AnyHashable]

        init(_ node: AXUIElement, destination: SkyDipDestination? = nil, target: SkyDipTarget? = nil) {
            var attributes = AX.attributes(node, ["AXRole", "AXTitle", "AXDescription", "AXSelected", "AXExpanded"])
            if let role = attributes["AXRole"] as? String, buttons.contains(role) {
                attributes["AXValue"] = AX.value(node, "AXValue")
            }
            var document: String?
            if destination != nil, let window = target?.window {
                document = AX.value(window, "AXDocument") as? String
            }
            self.init(attributes, destination: destination, document: document)
        }

        init(_ attributes: [String: AnyObject], destination: SkyDipDestination? = nil, document: String? = nil) {
            self.destination = destination
            self.document = document
            role = attributes["AXRole"] as? String
            var values: [String: AnyHashable] = [:]
            // A hit test may return a container or the window itself.
            // Their titles can change independently of the requested click.
            if let role, buttons.contains(role) || ["AXImage", "AXCanvas", "AXGroup"].contains(role) {
                for name in ["AXTitle", "AXDescription"] {
                    if let text = attributes[name] as? String, !text.isEmpty { values[name] = text }
                }
            }
            for name in ["AXSelected", "AXExpanded"] {
                values[name] = attributes[name] as? Bool
            }
            if let role, buttons.contains(role) {
                if let number = attributes["AXValue"] as? NSNumber { values["AXValue"] = number }
                if let text = attributes["AXValue"] as? String { values["AXValue"] = text }
            }
            state = values
        }

        func arrived(at current: String?) -> Bool {
            guard role == "AXLink", let destination, let document, !document.isEmpty, let current,
                  current != document, let url = URL(string: current) else { return false }
            return SkyDipDestination(url) == destination
        }

        func changed(to after: Self) -> Bool {
            guard role != nil, role == after.role else { return false }
            return state.contains { key, value in
                guard let now = after.state[key] else { return false }
                return now != value
            }
        }

        func verify(_ node: AXUIElement, _ target: SkyDipTarget, _ permit: SkyDipPermit) -> SkyDipResult {
            SkyDipDesktop.verify(permit, seconds: 0.65, message: "Control change verified.") {
                guard let current = SkyDipDesktop.target(matching: target.pid), current.sameWindow(as: target)
                else { return false }
                if destination != nil, let window = current.window,
                   arrived(at: AX.value(window, "AXDocument") as? String) { return true }
                return AX.inWindow(node, target) && changed(to: Evidence(node))
            }
        }
    }
}
