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

    @Test func preferCompleteNavigationOverATruncatedOrInertReading() {
        for (partial, full) in [("Next", "Next tab."), ("Previous tabs", "Previous tab"),
                                ("switch to the next tap", "switch to the next tab"),
                                ("scroll up a bid", "Scroll up a bit."),
                                ("a little down", "scroll a little down"),
                                ("switch to the previous", "Switch to the previous window"),
                                ("Safari", "Launch Safari.")] {
            #expect(route(partial, full) == .route(full))
        }
        #expect(route("Scroll up a bit", "scroll up a bid") == .route("Scroll up a bit"))
        #expect(route("Can you scroll up slightly?", nil) == .route("Can you scroll up slightly?"))
    }

    @Test func aSharedSafeTargetIsDifferentFromDifferentTargets() {
        for (a, b) in [("Next window", "next tab"), ("Next song", "Next tab"),
                       ("Open the app", "Open Music"), ("Scroll up twice", "Scroll up once"),
                       ("Scroll up a page", "scroll down a bit"), ("Don't go back", "go back"),
                       ("Go to the previous tab", "Go to the previous app"), ("Selected", "Select it"),
                       ("Close", "Close Music"), ("Next Tuesday", "Next tab"),
                       ("Show me the red button", "Show me the blue button"),
                       ("Switch to March", "Switch to Mac"), ("Select Ali", "Select Alice"),
                       ("How do I scroll up?", "Scroll up"), ("I said next tab", "next tab"),
                       ("type in Notes", "type in Note"), ("Click a link", "click a sink"),
                       ("Scroll up, actually scroll down", "Scroll down"), ("Tab 3", "tab 2")] {
            #expect(route(a, b) == .repeatRequest)
            #expect(route(b, a) == .repeatRequest)
        }
    }

    @Test func anIndependentReadingCanResolveOnlyReversibleNavigation() {
        let pair = SkyDipSpeechChoice(apple: "Next app", second: "Next tab.", engine: .qwen)
        #expect(WhisperRouting(pair) == .repeatRequest)
        #expect(pair.needsNavigationVote)
        #expect(WhisperRouting(pair.voting("Next tab")) == .route("Next tab."))
        #expect(WhisperRouting(pair.voting("Next app.")) == .route("Next app"))
        #expect(WhisperRouting(pair.voting("Previous tab")) == .repeatRequest)
        #expect(WhisperRouting(pair.voting("Don't switch tab")) == .repeatRequest)
        for (a, b) in [("Next time", "Next tab"), ("New tab", "Next tab"),
                       ("Click A", "Click B"), ("Close Notes", "Close Music"),
                       ("Next window", "Previous tab"), ("type next app", "next tab")] {
            let dispute = SkyDipSpeechChoice(apple: a, second: b, engine: .qwen)
            #expect(!dispute.needsNavigationVote)
            #expect(WhisperRouting(dispute.voting(b)) == .repeatRequest)
        }
    }

    @Test func quietSpeechKeepsTheWholeCommandWhenOnlyTheOpeningVerbWasClipped() {
        for (partial, full) in [("Back to the previous window", "Switch back to the previous window."),
                                ("Witch to the last window", "Switch to the last window"),
                                ("Roll down a little", "Scroll down a little"),
                                ("Go to the previous", "Go to the previous tab")] {
            #expect(route(partial, full) == .route(full))
        }
        for bad in ["Don't go to the previous tab", "click the previous tab", "close the previous tab",
                    "not to the previous tab", "how to the previous tab", "wait to the previous tab"] {
            #expect(route(bad, "Go to the previous tab") == .repeatRequest)
        }
        #expect(route("Find the most recent train", "Find the most recent train.") ==
                .route("Find the most recent train"))
    }

    @Test func informationSearchDoesNotOpenFindForComparisons() {
        for goal in ["Find the lowest total including tax", "Find the highest rating",
                     "Find the earliest train", "Find the fastest flight"] {
            #expect(SkyDipIntent.complexSearch(goal.lowercased()))
            let steps = try? SkyDipIntent.plan(goal)
            #expect(steps == [.goal(goal)])
        }
        #expect(!SkyDipIntent.complexSearch("find lowest common denominator"))
        #expect(!SkyDipIntent.complexSearch("find the word highest"))
    }

    @Test func spokenMagnitudeAndDirectionStayBounded() {
        #expect(SkyDipCommand.parse("scroll up a little") == .scroll(-1))
        #expect(SkyDipCommand.parse("scroll a bit down") == .scroll(1))
        #expect(SkyDipCommand.parse("scroll down a lot") == .scroll(3))
        #expect(SkyDipCommand.parse("scroll slightly up") == .scroll(-1))
        #expect(SkyDipCommand.parse("scroll down a little and click send") == nil)
        #expect(SkyDipCommand.parse("scroll a little up twice") == nil)
    }
}
