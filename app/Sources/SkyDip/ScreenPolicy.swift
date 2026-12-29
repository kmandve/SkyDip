import AppKit
import MiniSkydiveKit

/// Keep ordinary questions off the screenshot path when the visible text
/// already supplies enough information. Control checks use fresh AX data.
enum ScreenPolicy {
    private static let visual: Set<Substring> = [
        "look", "looks", "changed", "changes", "above", "below", "beside", "adjacent", "underneath", "left", "right",
        "corner", "arrow", "middle", "top", "bottom", "icon", "icons", "image", "images", "picture", "pictures",
        "photo", "screenshot", "illustration", "video", "chart", "diagram", "graph", "map", "logo", "logos", "canvas",
        "color", "colour", "colors", "colours", "blue", "green", "yellow", "purple", "gray", "grey", "red", "orange",
        "pink", "black", "white", "highlighted", "shape", "pointer", "pointing", "cursor", "layout", "style",
        "design", "visual", "appearance", "drawing", "marked", "circled", "codepoint", "font", "bold", "waveform"
    ]

    static func needsWindow(_ text: String) -> Bool {
        guard AnswerRequest.explanation(text) else { return true }
        let parts = Set(text.lowercased().split { !$0.isLetter })
        return !parts.isDisjoint(with: ["this", "that", "these", "those", "here", "screen", "page", "window",
                                        "current", "button", "menu", "dialog", "error", "selected", "selection"]) ||
            !parts.isDisjoint(with: visual)
    }

    static func needsPixels(_ text: String, view: SkyDipView) -> Bool {
        guard view.complete, view.visibleText.count >= 3, view.visibleText.count < 96,
              view.visibleText.reduce(0, { $0 + $1.utf8.count }) >= 112 else { return true }
        let parts = Set(text.lowercased().split { !$0.isLetter })
        if !parts.isDisjoint(with: visual) { return true }
        return text.localizedCaseInsensitiveContains("next to") || text.localizedCaseInsensitiveContains("what do you see")
    }
}

extension Desk {
    var canReadImages: Bool {
        guard images, !paused, #available(macOS 14, *) else { return false }
        return CGPreflightScreenCaptureAccess()
    }
}
