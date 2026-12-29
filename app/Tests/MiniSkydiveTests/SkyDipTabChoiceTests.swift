import Foundation
import Testing
@testable import MiniSkydiveKit

struct SkyDipTabChoiceTests {
    @Test func proofUsesOnlyOrderedTabIdentitiesAndTheSelectedItem() throws {
        let before = try #require(SkyDipTabWitness([41, 42, 43], selected: 1))
        #expect(SkyDipTabWitness([41, 41], selected: 1) == nil)
        #expect(SkyDipTabWitness([41], selected: 1) == nil)
        #expect(before.proves(.select(2), after: SkyDipTabWitness([41, 42, 43], selected: 2)))
        #expect(!before.proves(.select(2), after: SkyDipTabWitness([42, 41, 43], selected: 2)))
        #expect(!before.proves(.select(2), after: SkyDipTabWitness([41, 42, 43], selected: 1)))
        #expect(!before.proves(.select(2), after: nil))
        #expect(before.proves(.open, after: SkyDipTabWitness([41, 42, 77, 43], selected: 2)))
        #expect(!before.proves(.open, after: SkyDipTabWitness([41, 42, 43, 77], selected: 1)))
        #expect(!before.proves(.open, after: SkyDipTabWitness([41, 42, 43, 66, 77], selected: 4)))
        #expect(!before.proves(.open, after: SkyDipTabWitness([41, 43, 42, 77], selected: 3)))
        #expect(before.proves(.close, after: SkyDipTabWitness([41, 43], selected: 1)))
        #expect(!before.proves(.close, after: SkyDipTabWitness([41, 42], selected: 1)))
        #expect(!before.proves(.close, after: SkyDipTabWitness([41, 77], selected: 0)))
        #expect(!before.proves(.close, after: before))
    }

    @Test func scrollEvidenceRejectsInvalidRangesAndUnrelatedMotion() {
        let down = SkyDipScrollSignal(direction: 1, value: 0.5, minimum: 0, maximum: 1)
        #expect(down?.advanced(to: 0.6) == true)
        #expect(down?.advanced(to: 0.3) == false)
        #expect(down?.advanced(to: 0.5) == false)
        #expect(down?.advanced(to: 2) == false)
        #expect(SkyDipScrollSignal(direction: 1, value: 1, minimum: 0, maximum: 1) == nil)
        #expect(SkyDipScrollSignal(direction: -1, value: 0, minimum: 0, maximum: 1) == nil)
        #expect(SkyDipScrollSignal(direction: 1, value: .nan, minimum: 0, maximum: 1) == nil)
        #expect(SkyDipScrollSignal(direction: -1, value: 27, minimum: 0, maximum: 300)?.advanced(to: 13) == true)
    }
    @Test func naturalTabRequestsStayLocal() throws {
        for request in ["Go to tab 3", "Switch to the third tab", "Tab number three", "Switch to tab three",
                        "Could you switch to the 3rd tab?", "Select the third browser tab", "Take me to tab #3"] {
            #expect(SkyDipCommand.parse(SkyDipIntent.canonical(request)) == .selectTab(.position(3)))
        }
        #expect(SkyDipCommand.parse("Go to the last tab") == .selectTab(.last))
        #expect(SkyDipCommand.parse("Switch to my Calendar tab") == .selectTab(.title("calendar")))
        #expect(SkyDipCommand.parse("Go to the tab called Inbox") == .selectTab(.title("inbox")))
        #expect(SkyDipCommand.parse("Switch to the GitHub tab") == .selectTab(.title("github")))
        #expect(SkyDipCommand.parse("Open a new tab") == .newTab)
        #expect(SkyDipCommand.parse("Switch to the next tab") == .nextTab)
        #expect(try SkyDipIntent.plan("In Chrome, go to the last tab then scroll down") ==
                [.switchTo("com.google.Chrome"), .key(.selectTab(.last)), .key(.scroll(1))])
        #expect(try SkyDipIntent.plan("Task go to tab 3") == [.key(.selectTab(.position(3)))])
    }

    @Test func ambiguousOrIndirectTabPhrasesDoNotAct() throws {
        for input in ["Go to tab 0", "Tab -1", "Tab 202", "Open the tab", "How do I switch to the first tab?",
                      "Switch to the first or second tab", "Switch to the next tab then close the last tab",
                      "Next time", "Don't switch to tab one", "Tab 2.7", "Switch to the first tab if ready",
                      "Switch to the new tab", "Go to the not ready tab", "Select the profile tab then open Mail"] {
            if case .selectTab = SkyDipCommand.parse(SkyDipIntent.canonical(input)) {
                Issue.record("Unexpected tab selection for \(input)")
            }
        }
    }

    @Test func wholeTitleOrUniqueWordsOnly() throws {
        #expect(SkyDipCommand.parse("Go to the other tab") == .selectTab(.other))
        #expect(SkyDipCommand.parse("Switch back to the other tab") == .selectTab(.other))
        #expect(SkyDipCommand.parse("Switch to the tab with my itinerary") == .selectTab(.title("itinerary")))
        #expect(SkyDipCommand.parse("Take me to the tab showing the sales report") == .selectTab(.title("sales report")))
        #expect(SkyDipCommand.parse("Switch to the tab named Other") == .selectTab(.title("other")))
        #expect(try SkyDipTabChoice.other.resolve(["A", "B"], selected: 0) == 1)
        #expect(try SkyDipTabChoice.other.resolve(["A", "B"], selected: 1) == 0)
        #expect(throws: SkyDipBlock.ambiguous) { try SkyDipTabChoice.other.resolve(["A", "B", "C"], selected: 0) }
        #expect(throws: SkyDipBlock.ambiguous) { try SkyDipTabChoice.other.resolve(["A", "B"], selected: nil) }
        #expect(throws: SkyDipBlock.ambiguous) { try SkyDipTabChoice.other.resolve(["A"], selected: 0) }
        let titles = ["Meeting notes – Work", "SkyDip · GitHub", "Calendar", "Calendar – Alex", "My Inbox – Mail"]
        #expect(try SkyDipTabChoice.title("work").resolve(titles) == 0)
        #expect(try SkyDipTabChoice.title("github").resolve(titles) == 1)
        #expect(try SkyDipTabChoice.title("calendar").resolve(titles) == 2)
        #expect(try SkyDipTabChoice.title("my inbox").resolve(titles) == 4)
        #expect(try SkyDipTabChoice.last.resolve(titles) == 4)
        #expect(try SkyDipTabChoice.position(3).resolve(titles) == 2)
        #expect(throws: SkyDipBlock.ambiguous) {
            try SkyDipTabChoice.title("calendar").resolve(["Calendar · Home", "Calendar – Work"])
        }
        #expect(throws: SkyDipBlock.ambiguous) { try SkyDipTabChoice.title("calendar").resolve(titles + ["Calendar"]) }
        #expect(throws: SkyDipBlock.invalid) { try SkyDipTabChoice.position(6).resolve(titles) }
        #expect(throws: SkyDipBlock.invalid) { try SkyDipTabChoice.title("git").resolve(titles) }
        #expect(throws: SkyDipBlock.ambiguous) { try SkyDipTabChoice.title("work").resolve(titles + [""]) }
        #expect(!SkyDipInput.allowedApp("com.apple.TextEdit", for: .selectTab(.last)))
    }
}
