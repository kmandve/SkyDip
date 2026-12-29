import AppKit
import ApplicationServices
import MiniSkydiveKit
import ScreenCaptureKit
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

struct Captured: @unchecked Sendable {
    let image: CGImage
    let source: SkyDipTarget
    let capturedAt: TimeInterval
    let windowID: CGWindowID

    /// Encode exactly the region shown in the one-request disclosure. No full-image fallback.
    func previewJPEG(around point: CGPoint) -> Data? {
        let bounds = source.bounds
        guard !bounds.isEmpty, bounds.contains(point), image.width > 1, image.height > 1 else { return nil }
        let x = (point.x - bounds.minX) * CGFloat(image.width) / bounds.width
        let y = (point.y - bounds.minY) * CGFloat(image.height) / bounds.height
        let w = min(512, image.width / 2), h = min(320, image.height / 2)
        let box = CGRect(x: max(0, min(Int(x) - w / 2, image.width - w)),
                         y: max(0, min(Int(y) - h / 2, image.height - h)), width: w, height: h)
        guard let part = image.cropping(to: box) else { return nil }
        return NSBitmapImageRep(cgImage: part).representation(using: .jpeg, properties: [.compressionFactor: 0.84])
    }

    func labels() throws -> [String] {
        try textRegions().map { String($0.0.prefix(100)) }
    }

    /// Vision reports normalized lower-left line boxes. Captures are one
    /// unshadowed, uncropped window, so use its original global Quartz points.
    func textRegions(_ request: VNRecognizeTextRequest = WindowOCR.full.request(),
                     limit: Int = 160) throws -> [(String, CGRect)] {
        try Task.checkCancellation()
        try VNImageRequestHandler(cgImage: image).perform([request])
        try Task.checkCancellation()
        return (request.results ?? []).prefix(limit).compactMap { observation -> (String, CGRect)? in
            guard let match = observation.topCandidates(1).first,
                  let rect = SkyDipScene.quartzBox(observation.boundingBox, in: source.bounds) else { return nil }
            return (match.string, rect)
        }
    }
}

enum SkyVision {
    static func isExcluded(_ id: String, exclusions: String) -> Bool {
        let extra = exclusions.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let blocked = ["password", "keychain", "authenticator", "terminal", "iterm", "warp", "bitwarden",
                       "systempreferences", "strongbox", "chrome.remote", "wallet", "keepass"]
        return id.isEmpty || id == Bundle.main.bundleIdentifier ||
            extra.contains(id.lowercased()) || blocked.contains(where: id.lowercased().contains)
    }

    private static func read(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func frame(_ position: Any, _ size: Any) -> CGRect? {
        guard CFGetTypeID(position as CFTypeRef) == AXValueGetTypeID(),
              CFGetTypeID(size as CFTypeRef) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: origin, size: dimensions)
    }

    static func allowed(_ target: SkyDipTarget) -> Bool {
        guard AXIsProcessTrusted(),
              !isExcluded(target.bundleID, exclusions: UserDefaults.standard.string(forKey: "ExcludedApps") ?? ""),
              let app = NSWorkspace.shared.frontmostApplication, app.isActive else { return false }
        return app.processIdentifier == target.pid && app.bundleIdentifier == target.bundleID
    }

    private static func safeWindow(_ target: SkyDipTarget) throws -> AXUIElement {
        try Task.checkCancellation()
        guard allowed(target) else { throw SkyDipBlock.changed }
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.065)
        guard let element = read(app, kAXFocusedWindowAttribute),
              CFGetTypeID(element) == AXUIElementGetTypeID(),
              target.owns(window: element as! AXUIElement) else { throw SkyDipBlock.changed }
        if let focus = read(app, kAXFocusedUIElementAttribute), CFGetTypeID(focus) == AXUIElementGetTypeID() {
            let focused = focus as! AXUIElement
            AXUIElementSetMessagingTimeout(focused, 0.04)
            if read(focused, kAXSubroleAttribute) as? String == "AXSecureTextField" ||
                read(focused, "AXProtectedContent") as? Bool == true {
                throw SkyError("Protected field. Screen reading is paused.")
            }
        }
        return element as! AXUIElement
    }

    static func containsURL(_ text: String) -> Bool {
        text.contains("://") || text.localizedCaseInsensitiveContains("mailto:") ||
            text.localizedCaseInsensitiveContains("javascript:")
    }

    static func inspect(_ target: SkyDipTarget, pointer: CGPoint, time: TimeInterval) throws -> SkyDipView {
        let window = try safeWindow(target)
        SkyDipInput.prepareBrowser(target)
        let fields = ["AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXPosition", "AXSize",
                      "AXChildren", "AXHidden", "AXProtectedContent", "AXURL"] as CFArray
        var queue = [window], found: [SkyDipCandidate] = []
        var complete = true
        var index = 0, visible = [String]()
        let fieldsWithContents: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField",
                                                "AXSecureTextField", "AXEditableText", "AXTextView"]
        let deadline = ProcessInfo.processInfo.systemUptime + 0.15
        let roles: Set<String> = ["AXRow", "AXCheckBox", "AXRadioButton", "AXTab", "AXButton", "AXLink",
                                  "AXTextField", "AXTextArea", "AXComboBox", "AXPopUpButton", "AXDisclosureTriangle"]
        while index < queue.count && found.count < 80 {
            try Task.checkCancellation()
            guard ProcessInfo.processInfo.systemUptime < deadline else { break }
            let node = queue[index]
            index += 1
            AXUIElementSetMessagingTimeout(node, 0.04)
            var result: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(node, fields, [], &result) == .success,
                  let values = result as? [Any], values.count == 10,
                  let role = values[0] as? String else { complete = false; continue }
            if values[7] as? Bool == true { continue }
            if role == "AXSecureTextField" || values[1] as? String == "AXSecureTextField" || values[8] as? Bool == true {
                throw SkyError("Protected window. Choose a different window.")
            }
            // Text descendants of editable fields can contain private input.
            if !fieldsWithContents.contains(role), let nested = values[6] as? [AXUIElement] {
                if nested.count > 600 - queue.count { complete = false }
                queue.append(contentsOf: nested.prefix(600 - queue.count))
            }
            guard roles.contains(role) || (role == "AXStaticText" && visible.count < 96), let box = frame(values[4], values[5]), !box.isEmpty,
                  target.bounds.contains(box.midpoint) else { continue }
            let label = [values[2], values[3]].compactMap { $0 as? String }.first {
                !$0.isEmpty && $0.count <= 100 && !$0.contains("\n")
            }
            if role == "AXStaticText" {
                if let text = label ?? (read(node, "AXValue") as? String), !text.isEmpty, !containsURL(text) {
                    visible.append(String(text.prefix(140)))
                }
                continue
            }
            // Share the executor's static-title/placeholder fallback. AXValue
            // on an editable field could expose user data and is never a label.
            if let name = label ?? SkyDipInput.controlLabel(node), !name.isEmpty,
               name.count <= 160, !name.contains("\n"), !containsURL(name) {
                let url = role == "AXLink" ? (values[9] as? URL ?? (values[9] as? String).flatMap(URL.init(string:))) : nil
                found.append(.init(label: name, role: role, bounds: box, url: url))
            }
        }
        _ = try safeWindow(target)
        return SkyDipView(target: target, candidates: found, pointer: pointer, time: time, visibleText: visible,
                          complete: complete && index == queue.count)
    }

    /// Preserve small on-screen type on Retina displays and avoid upscaling
    /// external displays. A preview can request a lower bound on the pixel budget.
    static func captureDimensions(points: CGSize, scale: CGFloat, maxEdge: Int) -> (Int, Int) {
        let scale = scale.isFinite ? min(2, max(1, scale)) : 1
        return ScreenCaptureEngine.scaledDimensions(
            width: max(2, Int(points.width * scale)), height: max(2, Int(points.height * scale)),
            maxEdge: min(maxEdge, 1920))
    }

    /// One foreground window only. No unfiltered display fallback or recording at idle.
    static func capture(_ target: SkyDipTarget, maxEdge: Int = 1920) async throws -> Captured {
        guard #available(macOS 14.0, *), CGPreflightScreenCaptureAccess() else {
            throw SkyError("Window images need Screen Recording access on macOS 14 or later.")
        }
        guard allowed(target) else { throw SkyDipBlock.changed }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        let matches = content.windows.filter {
            $0.owningApplication?.processID == target.pid && $0.windowLayer == 0 &&
            abs($0.frame.minX - target.bounds.minX) < 2 && abs($0.frame.minY - target.bounds.minY) < 2 &&
            abs($0.frame.width - target.bounds.width) < 2 && abs($0.frame.height - target.bounds.height) < 2
        }
        guard matches.count == 1, let window = matches.first else { throw SkyDipBlock.changed }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let size = captureDimensions(points: window.frame.size, scale: CGFloat(filter.pointPixelScale), maxEdge: maxEdge)
        config.width = size.0
        config.height = size.1
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        _ = try safeWindow(target)
        let time = ProcessInfo.processInfo.systemUptime
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        _ = try safeWindow(target)
        return Captured(image: image, source: target, capturedAt: time, windowID: window.windowID)
    }

    static var supportsVision: Bool {
        #if compiler(>=6.4) && canImport(FoundationModels)
        if #available(macOS 27.0, *) { return SystemLanguageModel.default.capabilities.contains(.vision) }
        #endif
        return false
    }

    #if compiler(>=6.2) && canImport(FoundationModels)
    @available(macOS 26.0, *)
    private static func comparisonSchema() throws -> GenerationSchema {
        typealias Schema = DynamicGenerationSchema
        let text = Schema(type: String.self)
        return try GenerationSchema(root: Schema(name: "Comparison", properties: [
            .init(name: "facts", schema: text), .init(name: "answer", schema: text)
        ]), dependencies: [])
    }

    @available(macOS 26.0, *)
    private static func decisionSchema(_ actions: Set<SkyDipChoice.Action>) throws -> GenerationSchema {
        typealias Schema = DynamicGenerationSchema
        var alternatives = [Schema]()
        func add(_ name: String, _ kinds: [SkyDipChoice.Action], _ fields: [Schema.Property]) {
            let allowed = kinds.filter(actions.contains).map(\.rawValue)
            guard !allowed.isEmpty else { return }
            let verb = Schema(name: name + "Action", anyOf: allowed)
            alternatives.append(Schema(name: name, properties: [.init(name: "action", schema: verb)] + fields))
        }
        let id = Schema.Property(name: "id", schema: Schema(type: Int.self))
        let text = Schema.Property(name: "text", schema: Schema(type: String.self))
        add("EnterText", [.fill], [id, text])
        add("PressControl", [.choose], [id])
        add("Respond", [.answer, .clarify, .wait, .draft], [text])
        add("Navigate", [.down, .up, .next, .previous], [])
        add("VisualTarget", [.point], [.init(name: "x", schema: Schema(type: Int.self)),
                                      .init(name: "y", schema: Schema(type: Int.self)), text])
        return try GenerationSchema(root: Schema(name: "NextStep", anyOf: alternatives), dependencies: [])
    }
    #endif

    static func local(prompt: String, frame: Captured?, actions: Set<SkyDipChoice.Action>? = nil,
                      comparison: Bool = false) async throws -> String {
        #if compiler(>=6.2) && canImport(FoundationModels)
        if #available(macOS 26.0, *), SystemLanguageModel.default.availability == .available {
            try Task.checkCancellation()
            let session = await PreparedModel.take()
            let schema = try comparison ? comparisonSchema() : actions.map(decisionSchema)
            #if compiler(>=6.4)
            let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 384)
            if #available(macOS 27.0, *), let frame, SystemLanguageModel.default.capabilities.contains(.vision) {
                if let schema {
                    return try await session.respond(schema: schema, options: options) {
                        prompt
                        Attachment(frame.image)
                    }.content.jsonString
                }
                let response = try await session.respond(options: options) {
                    prompt
                    Attachment(frame.image)
                }
                return response.content
            }
            #else
            let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 384)
            #endif
            if let schema {
                return try await session.respond(to: prompt, schema: schema, options: options).content.jsonString
            }
            return try await session.respond(to: prompt, options: options).content
        }
        #endif
        throw SkyError("Enable Apple Intelligence or choose a verified free profile. Shortcuts still work.")
    }
}

private extension CGRect {
    var midpoint: CGPoint { CGPoint(x: midX, y: midY) }
}

extension SkyVision {
    /// Request only the selected text. Never copy it through the system pasteboard.
    static func selection(_ target: SkyDipTarget) throws -> String {
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        guard let focused = read(app, "AXFocusedUIElement"),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { throw SkyDipBlock.changed }
        let node = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(node, 0.08)
        guard let role = read(node, "AXRole") as? String,
              ["AXStaticText", "AXTextArea", "AXWebArea", "AXGroup"].contains(role),
              read(node, "AXSubrole") as? String != "AXSecureTextField",
              read(node, "AXProtectedContent") as? Bool != true,
              let selected = read(node, "AXSelectedText") as? String, !selected.isEmpty else {
            throw SkyError("Select text in a supported document first.")
        }
        return selected
    }
}

extension SkyVision {
    /// Called early during explicit task entry. No user text, image, or model
    /// answer is ever stored in this slot. Sessions with history never return.
    @MainActor static func prewarm() {
        #if compiler(>=6.2) && canImport(FoundationModels)
        if #available(macOS 26.0, *), !Task.isCancelled,
           !ProcessInfo.processInfo.isLowPowerModeEnabled,
           SystemLanguageModel.default.availability == .available {
            PreparedModel.start()
        }
        #endif
    }

    @MainActor static func cancelPrewarm() {
        #if compiler(>=6.2) && canImport(FoundationModels)
        if #available(macOS 26.0, *) { PreparedModel.clear() }
        #endif
    }
}

#if compiler(>=6.2) && canImport(FoundationModels)
@available(macOS 26.0, *)
@MainActor
private enum PreparedModel {
    private static var pending: LanguageModelSession?
    private static var expiry: Task<Void, Never>?

    static func start() {
        guard pending == nil else { return }
        let session = LanguageModelSession(model: SystemLanguageModel.default)
        pending = session
        session.prewarm()
        expiry = Task {
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            if !Task.isCancelled { clear() }
        }
    }

    static func clear() {
        expiry?.cancel()
        expiry = nil
        pending = nil
    }

    static func take() -> LanguageModelSession {
        defer { clear() }
        return pending ?? LanguageModelSession(model: SystemLanguageModel.default)
    }
}
#endif
