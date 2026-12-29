import Foundation
import Testing
@testable import SkyDip
@testable import MiniSkydiveKit

@MainActor struct SkyDipWhisperRoutingTests {
    private func route(_ apple: String, _ quiet: String?) -> WhisperRouting {
        WhisperRouting(.init(apple: apple, second: quiet, engine: .qwen))
    }

    @Test func aHeldRequestShouldNotRequireAPickerForCosmeticDifferences() {
        for (a, b) in [("Click on the blue button.", "click the blue button"),
                       ("What time is the train?", "what time is the train"),
                       ("Show me the agenda", "show me the agenda."),
                       ("Find rates for Friday.", "find rates for Friday"),
                       ("Open the profile with my name", "open the profile with my name."),
                       ("Close the window", "close the window."),
                       ("Please open Music", "Launch Music"),
                       ("Switch to the next tab.", "Next tab")] {
            guard case .route = route(a, b) else { Issue.record("Unnecessary choice for \(a)"); continue }
        }
        #expect(route("Open Safari.", nil) == .route("Open Safari."))
        #expect(route("", "Next tab.") == .route("Next tab."))
        #expect(route("Switch to Chrome", "Google Chrome") == .route("Switch to Chrome"))
        #expect(route("previous tap", "previous tab") == .route("previous tab"))
    }

    @Test func neverTreatContradictionsAsSpeechCleanup() {
        for (a, b) in [("Open Music", "Close Music"), ("Open Chrome", "Open Notes"),
                       ("Open Safari", "Don't open Safari"), ("Open Chrome?", "Open Chrome"),
                       ("Don't press that", "Press that"), ("'Open Notes'", "open notes"),
                       ("Next tab", "Previous tab"), ("Click Kai", "Click Kay"),
                       ("Open Notes", "Actually open Calendar"), ("Go back", "Go forward"),
                       ("Click 1.5", "Click 15"), ("Switch to tab 1", "Switch to tab 2"),
                       ("Move left", "Move right"), ("Type A", "Type a"),
                       ("Find $15", "Find 15"), ("Open Chrome when ready", "Open Chrome"),
                       ("Click accept", "Click cancel"), ("Send reply", "Send payment"),
                       ("Delete the file", "Share the file"), ("Click here", "I think we click here"),
                       ("Type open Music", "open music"), ("Open Notes", "Open Music and Notes")] {
            #expect(route(a, b) == .repeatRequest)
            #expect(route(b, a) == .repeatRequest)
        }
    }

    @Test func aConfidentReadingStillUsesTheProductionGuardedRoute() {
        #expect(route("Empty trash.", "empty trash") == .route("Empty trash."))
        #expect(GuardedRequest.parse("Empty trash.") == .trash)
        #expect(route("Stop", "Click Continue") == .stop)
        #expect(route("Continue", "Privacy pause") == .privacy)
        #expect(route("", nil) == .repeatRequest)
        #expect(route("Type the words foo", "Type the words bar") == .repeatRequest)
    }
}
