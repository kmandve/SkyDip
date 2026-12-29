import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// All calls run on the input queue. Limit each cross-process AX request so
/// a hung app cannot hold up takeover or indefinitely delay the next request.
enum AX {
    static func attributes(_ element: AXUIElement, _ names: [String]) -> [String: AnyObject] {
        AXUIElementSetMessagingTimeout(element, 0.030)
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray,
                AXCopyMultipleAttributeOptions(rawValue: 0), &result) == .success,
              let values = result as? [AnyObject], values.count == names.count else { return [:] }
        return Dictionary(uniqueKeysWithValues: zip(names, values))
    }

    static func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
        AXUIElementSetMessagingTimeout(element, 0.030)
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    static func element(_ object: AnyObject?) -> AXUIElement? {
        guard let object, CFGetTypeID(object) == AXUIElementGetTypeID() else { return nil }
        return (object as! AXUIElement)
    }

    static func read<T>(_ object: AnyObject?, type: AXValueType, into result: inout T) -> Bool {
        guard let object, CFGetTypeID(object) == AXValueGetTypeID() else { return false }
        let value = object as! AXValue
        guard AXValueGetType(value) == type else { return false }
        return withUnsafeMutablePointer(to: &result) { AXValueGetValue(value, type, $0) }
    }

    static func inWindow(_ node: AXUIElement, _ target: SkyDipTarget) -> Bool {
        var pid: pid_t = 0
        guard let expected = target.window, AXUIElementGetPid(node, &pid) == .success, pid == target.pid else {
            return false
        }
        if CFEqual(node, expected) { return true }
        guard let actual = element(value(node, "AXWindow")) else { return false }
        return CFEqual(expected, actual)
    }

    static func hit(_ point: CGPoint, _ target: SkyDipTarget) -> AXUIElement? {
        guard target.bounds.contains(point), point.x.isFinite, point.y.isFinite else { return nil }
        let root = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(root, 0.030)
        var result: AXUIElement?
        guard AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &result) == .success,
              let result, inWindow(result, target) else { return nil }
        return result
    }

    static func focused(_ target: SkyDipTarget) -> AXUIElement? {
        let app = AXUIElementCreateApplication(target.pid)
        guard let field = element(value(app, "AXFocusedUIElement")), inWindow(field, target) else { return nil }
        return field
    }

    static func center(_ node: AXUIElement, in bounds: CGRect) -> CGPoint? {
        let values = attributes(node, ["AXPosition", "AXSize"])
        var origin = CGPoint.zero, size = CGSize.zero
        guard read(values["AXPosition"], type: .cgPoint, into: &origin),
              read(values["AXSize"], type: .cgSize, into: &size),
              size.width > 0, size.height > 0 else { return nil }
        let point = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        return bounds.contains(point) ? point : nil
    }

    static func set(_ node: AXUIElement, _ name: String, _ data: CFTypeRef, permit: SkyDipPermit,
                    at point: CGPoint? = nil, kind: SkyDipDispatch.Kind = .edit) -> Bool {
        AXUIElementSetMessagingTimeout(node, 0.030)
        var status = AXError.failure
        guard permit.issue(at: point, kind: kind, { status = AXUIElementSetAttributeValue(node, name as CFString, data) })
        else { return false }
        return status == .success
    }

    /// Only descend through a few layers of application chrome. Reading a
    /// browser page, a document body or its full AX tree is unnecessary here.
    static func search(_ root: AXUIElement, limit: Int, seconds: TimeInterval,
                       match: (AXUIElement, String) -> Bool) {
        let until = ProcessInfo.processInfo.systemUptime + seconds
        var nodes = [root]
        var index = 0
        while index < nodes.count && ProcessInfo.processInfo.systemUptime < until {
            let node = nodes[index]
            index += 1
            let role = value(node, "AXRole") as? String ?? ""
            if match(node, role) { return }
            guard nodes.count < limit,
                  ["AXWindow", "AXToolbar", "AXGroup", "AXSplitGroup", "AXScrollArea", "AXUnknown"].contains(role)
            else { continue }
            var children: CFArray?
            if AXUIElementCopyAttributeValues(node, "AXChildren" as CFString, 0, limit - nodes.count, &children) == .success,
               let children = children as? [AnyObject] {
                nodes.append(contentsOf: children.compactMap(element))
            }
        }
    }
}

enum SkyDipDesktop {
    static func target() -> SkyDipTarget? {
        target(matching: nil)
    }

    /// Check process identity before reading any accessibility data on a recheck.
    static func target(matching pid: pid_t?) -> SkyDipTarget? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              pid == nil || app.processIdentifier == pid,
              let id = app.bundleIdentifier else { return nil }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        let active = AX.attributes(application, ["AXFocusedWindow", "AXFocusedUIElement"])
        guard let window = AX.element(active["AXFocusedWindow"]) else { return nil }
        if let focused = AX.element(active["AXFocusedUIElement"]) {
            let attrs = AX.attributes(focused, ["AXSubrole", "AXProtectedContent"])
            if attrs["AXSubrole"] as? String == "AXSecureTextField" ||
                attrs["AXProtectedContent"] as? Bool == true { return nil }
        }
        let details = AX.attributes(window, ["AXTitle", "AXPosition", "AXSize", "AXModal", "AXSheets"])
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AX.read(details["AXPosition"], type: .cgPoint, into: &position),
              AX.read(details["AXSize"], type: .cgSize, into: &size),
              size.width > 0, size.height > 0,
              details["AXModal"] as? Bool != true,
              (details["AXSheets"] as? [AnyObject] ?? []).isEmpty,
              app.isActive else { return nil }
        return SkyDipTarget(pid: app.processIdentifier, bundleID: id,
                            windowTitle: details["AXTitle"] as? String ?? "",
                            bounds: CGRect(origin: position, size: size), window: window)
    }

    static func perform(_ command: SkyDipCommand, _ expected: SkyDipTarget?, _ permit: SkyDipPermit) -> SkyDipResult {
        switch command {
        case .openApp(let bundle): return activate(bundle, permit)
        case .raiseWindow(let destination): return raise(destination, from: expected, permit: permit)
        case .calculate(let a, let b): return calculate(a, b, permit)
        default: break
        }
        guard let expected, let window = expected.window else { return .stale }
        switch command {
        case .nextTab, .previousTab, .newTab:
            return tab(command, expected, window, permit)
        case .selectTab(let choice):
            return selectTab(choice, expected, window, permit)
        case .web(let request):
            return browse(request, expected, window, permit)
        case .browserBack, .browserForward:
            return history(back: command == .browserBack, expected, window, permit)
        case .closeWindow, .closeTab, .quitApp:
            return close(command, expected, window, permit)
        case .selectProfile(let profile, let owner):
            return ChromePicker.select(profile, owner: owner, expected: expected, window: window, permit: permit)
        case .find(let query): return find(query, expected, permit)
        case .scroll(let count): return scroll(count, expected, permit)
        case .click(let point, let label): return click(point, label, expected, permit)
        case .draft(let text): return draft(text, expected, permit)
        case .press(let item): return SkyDipControls.press(item, expected, permit)
        case .focus(let item): return SkyDipControls.focus(item, expected, permit)
        case .fill(let item, let text): return SkyDipControls.fill(item, text, expected, permit)
        case .replace(let snapshot, let text): return SkyDipControls.replace(snapshot, text, expected, permit)
        case .gesture(let gesture): return gesture.perform(expected, permit)
        case .tap(let point, let label): return SkyDipControls.tap(point, label, expected, permit)
        case .reviewed(let binding): return binding.press(expected, permit: permit)
        default: return .unavailable
        }
    }

    private static func stillFocused(_ expected: SkyDipTarget) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == expected.pid,
              app.bundleIdentifier == expected.bundleID, let window = expected.window,
              let current = AX.element(AX.value(AXUIElementCreateApplication(expected.pid), "AXFocusedWindow"))
        else { return false }
        return CFEqual(window, current)
    }

    /// Poll only target-specific evidence with one deadline. Every wait is
    /// interruptible. The AX checks run off the main thread.
    static func verify(_ permit: SkyDipPermit, seconds: TimeInterval = 0.42, message: String,
                       matches: () -> Bool) -> SkyDipResult {
        let until = ProcessInfo.processInfo.systemUptime + seconds
        var wait: TimeInterval = 0.006
        while permit.active {
            if matches() { return SkyDipResult(.verified, message) }
            let left = until - ProcessInfo.processInfo.systemUptime
            guard left > 0 else { return .unconfirmed }
            Thread.sleep(forTimeInterval: min(left, wait))
            wait = min(wait * 1.5, 0.035)
        }
        return .stopped
    }

    /// Target the captured process. No modifier key is held across an await.
    /// Even a takeover between down and up must deliver the matching release.
    static func key(_ code: Int, _ flags: CGEventFlags, _ expected: SkyDipTarget,
                    _ permit: SkyDipPermit, at point: CGPoint? = nil) -> Bool {
        guard permit.active, stillFocused(expected),
              let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: false) else { return false }
        for event in [down, up] {
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: MiniSkydiveConstants.syntheticEventTag)
        }
        return permit.issue(at: point, kind: point == nil ? .key : .select) {
            down.postToPid(expected.pid)
            up.postToPid(expected.pid)
        }
    }

    static func activate(_ bundle: String, _ permit: SkyDipPermit, existingPID: pid_t? = nil) -> SkyDipResult {
        guard SkyDipApplications.allowed(bundle),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle),
              Bundle(url: url)?.bundleIdentifier == bundle else {
            return SkyDipResult(.denied, "That app isn't installed.")
        }
        if let existingPID {
            // A PID-scoped caller may verify its own foreground process but
            // can never ask Launch Services to open a second, personal copy.
            guard target(matching: existingPID)?.bundleID == bundle else { return .stale }
        } else if NSWorkspace.shared.frontmostApplication?.bundleIdentifier != bundle ||
            (AXIsProcessTrusted() && target() == nil) {
            let options = NSWorkspace.OpenConfiguration()
            options.activates = true
            guard permit.issue({
                NSWorkspace.shared.openApplication(at: url, configuration: options) { _, _ in }
            }) else { return .stopped }
        }
        let name = url.deletingPathExtension().lastPathComponent
        return verify(permit, seconds: 4, message: "\(name) is in front.") {
            guard let app = NSWorkspace.shared.frontmostApplication,
                  existingPID == nil || app.processIdentifier == existingPID,
                  app.bundleIdentifier == bundle, !app.isHidden, app.isFinishedLaunching else { return false }
            guard AXIsProcessTrusted() else { return true }
            let application = AXUIElementCreateApplication(app.processIdentifier)
            return AX.element(AX.value(application, "AXFocusedWindow")) != nil
        }
    }

    /// Verify disappearance of the specific window or tab that received the action.
    private static func close(_ command: SkyDipCommand, _ expected: SkyDipTarget,
                              _ window: AXUIElement, _ permit: SkyDipPermit) -> SkyDipResult {
        guard let app = NSRunningApplication(processIdentifier: expected.pid),
              app.bundleIdentifier == expected.bundleID, app.activationPolicy == .regular,
              stillFocused(expected) else { return .stale }
        let application = AXUIElementCreateApplication(expected.pid)
        func vanished() -> Bool {
            if app.isTerminated { return true }
            guard let raw = AX.value(application, "AXWindows") as? [AnyObject],
                  raw.allSatisfy({ AX.element($0) != nil }) else { return false }
            return !raw.contains(where: { CFEqual($0, window) })
        }
        switch command {
        case .quitApp(let bundle):
            guard bundle == expected.bundleID, target(matching: expected.pid) == expected else { return .stale }
            var requested = false
            guard permit.issue({ requested = app.terminate() }) else { return .stopped }
            guard requested else { return .init(.denied, "The app declined to quit.") }
            return verify(permit, seconds: 3, message: "Quit \(app.localizedName ?? "the app").") { app.isTerminated }
        case .closeWindow(let bundle):
            guard bundle == nil || bundle == expected.bundleID,
                  let button = AX.element(AX.value(window, "AXCloseButton")),
                  AX.inWindow(button, expected), AX.value(button, "AXEnabled") as? Bool == true,
                  target(matching: expected.pid) == expected else { return .unavailable }
            var status: AXError = .failure
            guard permit.issue(at: AX.center(button, in: expected.bounds), kind: .press, {
                status = AXUIElementPerformAction(button, kAXPressAction as CFString)
            }) else { return .stopped }
            guard status == .success || status == .cannotComplete else { return .unconfirmed }
            return verify(permit, seconds: 1.6, message: "Closed the window.", matches: vanished)
        case .closeTab:
            guard let before = readyTabs(window, expected, permit), let proof = before.proof,
                  proof.proves(.select(before.selected), after: tabs(before.group)?.proof),
                  target(matching: expected.pid) == expected else {
                return .init(.denied, "I can’t identify the active tab in this window.")
            }
            let selected = before.tabs[before.selected]
            guard key(kVK_ANSI_W, .maskCommand, expected, permit, at: AX.center(selected, in: expected.bounds))
            else { return .stale }
            return verify(permit, seconds: 1.4, message: "Closed the tab.") {
                if before.tabs.count == 1 { return vanished() }
                return stillFocused(expected) && proof.proves(.close, after: tabs(before.group)?.proof)
            }
        default: return .unavailable
        }
    }

    private static func calculate(_ a: Int, _ b: Int, _ permit: SkyDipPermit) -> SkyDipResult {
        let opened = activate("com.apple.calculator", permit)
        guard opened.verified else { return opened }
        var calculator: SkyDipTarget?
        let ready = verify(permit, seconds: 1, message: "") {
            calculator = target()
            return calculator?.bundleID == "com.apple.calculator"
        }
        guard ready.verified, let calculator, let window = calculator.window else { return .unconfirmed }
        let keypad = [kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3,
                      kVK_ANSI_Keypad4, kVK_ANSI_Keypad5, kVK_ANSI_Keypad6, kVK_ANSI_Keypad7,
                      kVK_ANSI_Keypad8, kVK_ANSI_Keypad9]
        func digits(_ number: Int) -> [Int] { String(number).compactMap { $0.wholeNumberValue.map { keypad[$0] } } }
        let keys = [kVK_Escape] + digits(a) + [kVK_ANSI_KeypadMultiply] + digits(b) + [kVK_ANSI_KeypadEnter]
        for code in keys {
            guard key(code, [], calculator, permit) else { return .unconfirmed }
        }
        let answer = String(a * b)
        return verify(permit, message: "Result " + answer + ".") {
            guard stillFocused(calculator) else { return false }
            var found = false
            AX.search(window, limit: 64, seconds: 0.05) { node, role in
                guard ["AXStaticText", "AXTextField", "AXTextArea"].contains(role),
                      let text = AX.value(node, "AXValue") as? String else { return false }
                let result = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: Locale.current.groupingSeparator ?? ",", with: "")
                found = result == answer
                return found
            }
            return found
        }
    }

    private struct TabID: Hashable {
        let node: AXUIElement
        static func == (lhs: Self, rhs: Self) -> Bool { CFEqual(lhs.node, rhs.node) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(node)) }
    }

    private struct Tabs {
        let group: AXUIElement
        let tabs: [AXUIElement]
        let selected: Int
        var proof: SkyDipTabWitness<TabID>? {
            SkyDipTabWitness(tabs.map { TabID(node: $0) }, selected: selected)
        }
    }

    private static func tabs(_ node: AXUIElement) -> Tabs? {
        let values = AX.attributes(node, ["AXTabs", "AXChildren", "AXValue"])
        guard let raw = (values["AXTabs"] as? [AnyObject]) ?? (values["AXChildren"] as? [AnyObject]),
              (1...100).contains(raw.count) else { return nil }
        let items = raw.compactMap(AX.element)
        guard items.count == raw.count else { return nil }
        if let selected = AX.element(values["AXValue"]),
           let index = items.firstIndex(where: { CFEqual($0, selected) }) {
            return Tabs(group: node, tabs: items, selected: index)
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.012
        for (index, item) in items.enumerated() {
            if ProcessInfo.processInfo.systemUptime >= deadline { break }
            let itemInfo = AX.attributes(item, ["AXValue", "AXSelected"])
            if itemInfo["AXValue"] as? Bool == true || itemInfo["AXSelected"] as? Bool == true {
                return Tabs(group: node, tabs: items, selected: index)
            }
        }
        return nil
    }

    private static func tabStrip(_ window: AXUIElement) -> Tabs? {
        var before: Tabs?
        AX.search(window, limit: 60, seconds: 0.05) { node, role in
            if role == "AXTabGroup" { before = tabs(node) }
            return before != nil
        }
        return before
    }

    private static func readyTabs(_ window: AXUIElement, _ expected: SkyDipTarget, _ permit: SkyDipPermit) -> Tabs? {
        if let current = tabStrip(window) { return current }
        guard permit.active, stillFocused(expected) else { return nil }
        SkyDipInput.prepareBrowser(expected)
        var found: Tabs?
        _ = verify(permit, seconds: 0.24, message: "") {
            guard stillFocused(expected) else { return true }
            found = tabStrip(window)
            return found != nil
        }
        return found
    }

    private static func selectTab(_ choice: SkyDipTabChoice, _ expected: SkyDipTarget,
                                  _ window: AXUIElement, _ permit: SkyDipPermit) -> SkyDipResult {
        guard let before = readyTabs(window, expected, permit), let proof = before.proof else {
            return .init(.denied, "I can’t see the tab bar in this window. Show it and try again.")
        }
        func label(_ tab: AXUIElement) -> String {
            let info = AX.attributes(tab, ["AXTitle", "AXDescription"])
            for key in ["AXTitle", "AXDescription"] {
                if let title = info[key] as? String, !title.isEmpty { return title }
            }
            return ""
        }
        var names = [String](repeating: "", count: before.tabs.count)
        if case .title = choice {
            let until = ProcessInfo.processInfo.systemUptime + 0.22
            for index in before.tabs.indices {
                guard permit.active else { return .stopped }
                guard ProcessInfo.processInfo.systemUptime < until else {
                    return .init(.denied, "I couldn’t check every title. Try a tab number.")
                }
                names[index] = label(before.tabs[index])
            }
        }
        let index: Int
        do { index = try choice.resolve(names, selected: before.selected) }
        catch SkyDipBlock.ambiguous {
            if choice == .other {
                return .init(.denied, "I see \(before.tabs.count) tabs. Say the title or tab number.")
            }
            return .init(.denied, "I can’t identify a single tab by that name. Say its number instead.")
        } catch {
            return .init(.denied, "No matching tab here. There are \(before.tabs.count) tabs in this window.")
        }
        let selected = before.tabs[index]
        guard AX.inWindow(selected, expected),
              let role = AX.value(selected, "AXRole") as? String, ["AXRadioButton", "AXTab"].contains(role),
              names[index].isEmpty || label(selected) == names[index],
              let current = tabs(before.group), proof.proves(.select(before.selected), after: current.proof),
              target(matching: expected.pid) == expected else { return .stale }
        if index == current.selected { return .init(.verified, "Already on tab \(index + 1).") }
        var status = AXError.failure
        guard permit.issue(at: AX.center(selected, in: expected.bounds), kind: .select, {
            status = AXUIElementPerformAction(selected, kAXPressAction as CFString)
        }) else {
            return .stopped
        }
        // A timed-out AX press can still have reached the browser. Inspect
        // selection and never send a speculative shortcut after that press.
        guard status == .success || status == .cannotComplete else { return .unavailable }
        return verify(permit, message: "Switched to tab \(index + 1).") {
            guard stillFocused(expected), let after = tabs(before.group) else { return false }
            return proof.proves(.select(index), after: after.proof)
        }
    }

    private static func tab(_ command: SkyDipCommand, _ expected: SkyDipTarget,
                            _ window: AXUIElement, _ permit: SkyDipPermit) -> SkyDipResult {
        guard let before = readyTabs(window, expected, permit), let proof = before.proof else {
            return .init(.denied, "I can’t identify the selected tab. Show the tab bar and try again.")
        }
        let isNew = command == .newTab
        let backwards = command == .previousTab
        let count = before.tabs.count
        let wanted = (before.selected + (backwards ? count - 1 : 1)) % count
        guard isNew || wanted != before.selected else {
            return .init(.denied, "This window has only one tab.")
        }
        let flags: CGEventFlags = isNew ? .maskCommand : (backwards ? [.maskControl, .maskShift] : .maskControl)
        let point = isNew ? nil : AX.center(before.tabs[wanted], in: expected.bounds)
        guard proof.proves(.select(before.selected), after: tabs(before.group)?.proof),
              target(matching: expected.pid) == expected,
              key(isNew ? kVK_ANSI_T : kVK_Tab, flags, expected, permit, at: point) else { return .stale }
        var created: TabID?
        let switched = verify(permit, seconds: isNew ? 1.3 : 0.65, message: isNew ? "New tab." : "Switched tab.") {
            guard stillFocused(expected), let after = tabs(before.group)?.proof,
                  proof.proves(isNew ? .open : .select(wanted), after: after) else { return false }
            if isNew { created = after.ordered[after.selected] }
            return true
        }
        guard isNew, switched.verified, let created else { return switched }
        func sameTab() -> Bool {
            guard stillFocused(expected), let after = tabs(before.group)?.proof else { return false }
            return after.ordered[after.selected] == created && proof.proves(.open, after: after)
        }
        guard sameTab() else { return .unconfirmed }
        // Keep page inputs out of the address-bar check, even if the page
        // happens to contain a field named “Search or enter website name”.
        if !addressFieldFocused(expected) {
            guard key(kVK_ANSI_L, .maskCommand, expected, permit) else { return .unconfirmed }
        }
        return verify(permit, seconds: 0.8, message: "New tab ready for search.") {
            sameTab() && addressFieldFocused(expected)
        }
    }

    private static func addressFieldFocused(_ expected: SkyDipTarget) -> Bool {
        guard var field = AX.focused(expected),
              let role = AX.value(field, "AXRole") as? String, ["AXTextField", "AXComboBox"].contains(role)
        else { return false }
        let attrs = AX.attributes(field, ["AXIdentifier", "AXDescription", "AXTitle", "AXPlaceholderValue"])
        let address = attrs.values.compactMap { $0 as? String }.contains { label in
            let text = label.lowercased().filter(\.isLetter)
            return ["address", "omnibox", "urlbar", "websitename", "smartsearch", "locationbar"].contains(where: { text.contains($0) })
        }
        for _ in 0..<14 {
            guard let parent = AX.element(AX.value(field, "AXParent")),
                  let role = AX.value(parent, "AXRole") as? String else { return false }
            if role == "AXWebArea" || role == "AXDialog" || role == "AXSheet" { return false }
            if role == "AXWindow" || role == "AXToolbar" { return address }
            field = parent
        }
        return false
    }

    /// Never use a tab title, typed address or the URL of a link in the page.
    /// Do not follow descendants of a web area into frames or page content.
    private static func document(_ window: AXUIElement) -> String? {
        func address(_ value: AnyObject?) -> String? {
            if let text = value as? String, !text.isEmpty { return text }
            return (value as? URL)?.absoluteString
        }
        if let current = address(AX.value(window, "AXDocument")) { return current }
        var found: String?
        AX.search(window, limit: 95, seconds: 0.045) { node, role in
            guard role == "AXWebArea", AX.value(node, "AXHidden") as? Bool != true,
                  let current = address(AX.value(node, "AXURL")) else { return false }
            found = current
            return true
        }
        return found
    }

    private static func history(back: Bool, _ expected: SkyDipTarget,
                                _ window: AXUIElement, _ permit: SkyDipPermit) -> SkyDipResult {
        SkyDipInput.prepareBrowser(expected)
        guard let before = document(window), let scheme = URL(string: before)?.scheme,
              ["https", "http"].contains(scheme) else {
            return .init(.denied, "I can’t verify the current web page. No shortcut sent.")
        }
        let original = tabStrip(window)
        guard target(matching: expected.pid) == expected,
              key(back ? kVK_ANSI_LeftBracket : kVK_ANSI_RightBracket, .maskCommand, expected, permit)
        else { return .stale }
        return verify(permit, seconds: 3, message: back ? "Went back." : "Went forward.") {
            guard stillFocused(expected), let now = document(window), now != before,
                  let scheme = URL(string: now)?.scheme, ["https", "http"].contains(scheme) else { return false }
            if let original {
                guard let active = tabs(original.group),
                      CFEqual(active.tabs[active.selected], original.tabs[original.selected]) else { return false }
            }
            return true
        }
    }

    /// Send a single reviewed HTTPS request to the currently running browser.
    /// Never type in an address bar or press Return in a possibly changed field.
    private static func browse(_ request: SkyDipWebRequest, _ expected: SkyDipTarget,
                               _ window: AXUIElement, _ permit: SkyDipPermit) -> SkyDipResult {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: expected.bundleID)
        guard apps.count == 1, let app = apps.first, app.processIdentifier == expected.pid,
              let url = app.bundleURL, Bundle(url: url)?.bundleIdentifier == expected.bundleID else {
            return .init(.denied, "I can’t identify a single browser process.")
        }
        SkyDipInput.prepareBrowser(expected)
        if let before = document(window), request.matches(before), target(matching: expected.pid) == expected {
            return .init(.verified, "Already on that page.")
        }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = false
        config.promptsUserIfNeeded = false
        guard target(matching: expected.pid) == expected else { return .stale }
        guard permit.issue({
            NSWorkspace.shared.open([request.url], withApplicationAt: url, configuration: config) { _, _ in }
        }) else { return .stopped }
        let message = request.query == nil ? "Opened \(request.url.host ?? "the site")." : "Opened search results."
        let result = verify(permit, seconds: 6, message: message) {
            guard stillFocused(expected), let current = document(window) else { return false }
            return request.matches(current)
        }
        if result.status == .unknown { return .init(.unknown, "Asked the browser to open it. I couldn’t confirm the address.") }
        return result
    }

    private static func find(_ query: String, _ expected: SkyDipTarget, _ permit: SkyDipPermit) -> SkyDipResult {
        guard key(kVK_ANSI_F, .maskCommand, expected, permit) else { return .stale }
        var search: AXUIElement?
        let revealed = verify(permit, message: "Find field focused.") {
            guard stillFocused(expected), let node = AX.focused(expected) else { return false }
            let attrs = AX.attributes(node, ["AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXPlaceholderValue"])
            guard attrs["AXRole"] as? String == "AXTextField" else { return false }
            let labels = ["AXTitle", "AXDescription", "AXPlaceholderValue"].compactMap { attrs[$0] as? String }
            guard attrs["AXSubrole"] as? String == "AXSearchField" ||
                    labels.contains(where: { $0.localizedCaseInsensitiveContains("find") }) else { return false }
            search = node
            return true
        }
        guard !query.isEmpty, revealed.verified, let search else { return revealed }
        guard let current = AX.focused(expected), CFEqual(current, search), stillFocused(expected),
              AX.set(search, "AXValue", query as CFString, permit: permit) else { return .unconfirmed }
        return verify(permit, message: "Find text entered.") {
            stillFocused(expected) && AX.value(search, "AXValue") as? String == query
        }
    }

    private static func scroll(_ count: Int, _ expected: SkyDipTarget, _ permit: SkyDipPermit) -> SkyDipResult {
        let bounds = expected.bounds
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let mouse = CGEvent(source: nil)?.location ?? center
        let point = bounds.insetBy(dx: 10, dy: 35).contains(mouse) ? mouse : center
        guard let initial = AX.hit(point, expected) else { return .stale }
        var element = initial
        let until = ProcessInfo.processInfo.systemUptime + 0.040
        var bar: AXUIElement?
        var anchor: (node: AXUIElement, origin: CGPoint, parent: AXUIElement)?
        for _ in 0..<16 {
            let attrs = AX.attributes(element, ["AXVerticalScrollBar", "AXParent", "AXRole", "AXPosition"])
            if anchor == nil, let role = attrs["AXRole"] as? String,
               ["AXRow", "AXCell", "AXStaticText", "AXHeading", "AXLink", "AXImage", "AXButton"].contains(role),
               let parent = AX.element(attrs["AXParent"]) {
                var origin = CGPoint.zero
                if AX.read(attrs["AXPosition"], type: .cgPoint, into: &origin), expected.bounds.contains(origin) {
                    anchor = (element, origin, parent)
                }
            }
            // Never prove a nested scroll with the outer window’s bar.
            if AX.element(attrs["AXVerticalScrollBar"]) == nil,
               let role = attrs["AXRole"] as? String, ["AXScrollArea", "AXWebArea"].contains(role) { break }
            if let scrollBar = AX.element(attrs["AXVerticalScrollBar"]) {
                bar = scrollBar
                break
            }
            guard let parent = AX.element(attrs["AXParent"]), ProcessInfo.processInfo.systemUptime < until else { break }
            element = parent
        }
        let signal: SkyDipScrollSignal?
        if let bar {
            let info = AX.attributes(bar, ["AXValue", "AXMinValue", "AXMaxValue"])
            guard let value = (info["AXValue"] as? NSNumber)?.doubleValue else {
                return .init(.denied, "I can’t measure this scroll area. Point at the content and try again.")
            }
            signal = SkyDipScrollSignal(direction: count, value: value,
                minimum: (info["AXMinValue"] as? NSNumber)?.doubleValue ?? 0,
                maximum: (info["AXMaxValue"] as? NSNumber)?.doubleValue ?? 1)
            guard signal != nil else {
                return .init(.denied, "I can’t scroll farther in this area.")
            }
        } else {
            signal = nil
            guard anchor != nil else {
                return .init(.denied, "Point at a line or row in the area to scroll.")
            }
        }
        guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                  wheel1: count > 0 ? -380 : 380, wheel2: 0, wheel3: 0),
              target() == expected, let hit = AX.hit(point, expected), CFEqual(hit, initial) else { return .stale }
        wheel.location = point
        wheel.setIntegerValueField(.eventSourceUserData, value: MiniSkydiveConstants.syntheticEventTag)
        guard permit.issue(at: point, kind: .scroll, { wheel.postToPid(expected.pid) }) else { return .stopped }
        return verify(permit, message: count > 0 ? "Scrolled down." : "Scrolled up.") {
            guard stillFocused(expected) else { return false }
            if let bar, let signal, let current = AX.value(bar, "AXValue") as? NSNumber {
                return signal.advanced(to: current.doubleValue)
            }
            guard signal == nil, let anchor, AX.inWindow(anchor.node, expected) else { return false }
            let info = AX.attributes(anchor.node, ["AXParent", "AXPosition"])
            var new = CGPoint.zero
            guard let parent = AX.element(info["AXParent"]), CFEqual(parent, anchor.parent),
                  AX.read(info["AXPosition"], type: .cgPoint, into: &new),
                  abs(new.x - anchor.origin.x) <= 1, abs(new.y - anchor.origin.y) < 900 else { return false }
            return count > 0 ? new.y < anchor.origin.y - 2 : new.y > anchor.origin.y + 2
        }
    }

    private static func click(_ point: CGPoint, _ label: String, _ expected: SkyDipTarget,
                              _ permit: SkyDipPermit) -> SkyDipResult {
        guard let hit = AX.hit(point, expected) else { return .stale }
        var item = hit
        for _ in 0..<5 {
            let attrs = AX.attributes(item, ["AXRole", "AXTitle", "AXDescription", "AXEnabled", "AXParent"])
            let role = attrs["AXRole"] as? String ?? ""
            if ["AXCheckBox", "AXRadioButton", "AXRow", "AXTab"].contains(role) {
                let labels = ["AXTitle", "AXDescription"].compactMap { attrs[$0] as? String }.filter { !$0.isEmpty }
                guard attrs["AXEnabled"] as? Bool != false,
                      labels.allSatisfy(SkyDipInput.safeLabel),
                      labels.contains(where: { $0.caseInsensitiveCompare(label) == .orderedSame }),
                      AX.inWindow(item, expected) else { return .unavailable }
                let row = role == "AXRow"
                let attr = row ? "AXSelected" : "AXValue"
                guard let initial = AX.value(item, attr) as? NSNumber, [0, 1].contains(initial.intValue),
                      role == "AXCheckBox" || !initial.boolValue,
                      target() == expected, let now = AX.hit(point, expected),
                      CFEqual(hit, now) else { return .stale }
                if row {
                    guard AX.set(item, attr, kCFBooleanTrue, permit: permit, at: point, kind: .select) else { return .unconfirmed }
                } else {
                    var status = AXError.failure
                    guard permit.issue(at: point, kind: .press, { status = AXUIElementPerformAction(item, "AXPress" as CFString) }) else {
                        return .stopped
                    }
                    guard status == .success else { return .unconfirmed }
                }
                return verify(permit, message: "Selection verified.") {
                    guard stillFocused(expected), let value = AX.value(item, attr) as? NSNumber else { return false }
                    return value.intValue == 1 - initial.intValue
                }
            }
            guard ["AXStaticText", "AXCell", "AXImage", "AXGroup"].contains(role),
                  let parent = AX.element(attrs["AXParent"]) else { break }
            item = parent
        }
        return .unavailable
    }

    private static func draft(_ text: String, _ expected: SkyDipTarget, _ permit: SkyDipPermit) -> SkyDipResult {
        guard let field = AX.focused(expected) else { return .unavailable }
        let attrs = AX.attributes(field, ["AXRole", "AXSubrole", "AXSelectedTextRange"])
        var selection = CFRange(location: 0, length: 0)
        guard attrs["AXRole"] as? String == "AXTextArea", attrs["AXSubrole"] as? String != "AXSecureTextField",
              AX.read(attrs["AXSelectedTextRange"], type: .cfRange, into: &selection), selection.length == 0,
              selection.location >= 0,
              let current = AX.focused(expected), CFEqual(field, current), target() == expected else {
            return SkyDipResult(.denied, "Place the insertion point in an editable document first.")
        }
        // AXSelectedText inserts directly. No clipboard, Return key, or ownership
        // of a global modifier is needed, even for Unicode drafts.
        guard AX.set(field, "AXSelectedText", text as CFString, permit: permit) else { return .unconfirmed }
        selection.length = text.utf16.count
        guard let range = AXValueCreate(.cfRange, &selection) else { return .unconfirmed }
        return verify(permit, message: "Draft inserted.") {
            var contents: CFTypeRef?
            guard stillFocused(expected),
                  AXUIElementCopyParameterizedAttributeValue(field, "AXStringForRange" as CFString,
                                                              range, &contents) == .success else { return false }
            return contents as? String == text
        }
    }
}
