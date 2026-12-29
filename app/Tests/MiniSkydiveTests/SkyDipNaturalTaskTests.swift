import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

struct SkyDipNaturalTaskTests {
    private let chrome = "com.google.Chrome"

    @Test func reviewAnAnswerInAnotherAppWithoutReinterpretingIt() throws {
        let notes = SkyDipStep.switchTo("com.apple.Notes")
        let review = SkyDipStep.insertResult
        for text in ["Summarize this and put it in Notes", "Summarize this then put the summary in Notes",
                     "Summarize this, then switch to Notes then type the result"] {
            #expect(try SkyDipIntent.plan(text) == [.consult("Summarize this"), notes, review])
        }
        #expect(try SkyDipIntent.plan("Put that in TextEdit") == [.switchTo("com.apple.TextEdit"), review])
        #expect(try SkyDipIntent.plan("In Chrome, summarize this and put the answer in Notes") ==
            [.switchTo(chrome), .consult("summarize this"), notes, review])
        #expect(try SkyDipIntent.plan("Read the title then copy that to Notes") ==
            [.consult("Read the title"), notes, review])
        #expect(SkyDipResultTransfer.draft("Open Chrome\nthen click Sign in") == .draft("Open Chrome then click Sign in"))
        #expect(SkyDipResultTransfer.draft("   \n") == nil)
        #expect(SkyDipResultTransfer.draft("abc\u{1B}def") == nil)
        #expect(SkyDipResultTransfer.draft(String(repeating: "X", count: 2049)) == nil)
        for text in ["don't put it in Notes", "Type put that in Notes", "Open Terminal and put it in Notes",
                     "Summarize this and put it in Notes then send it", "Put that in Terminal", "put it in MissingApp",
                     "Could you explain how to put it in Notes?", "Here’s how I summarize this and put it in Notes"] {
            let result = try? SkyDipIntent.plan(text)
            #expect(result?.contains(review) != true, "\(text)")
        }
    }

    @Test func conversationAndMultipleApps() throws {
        for request in ["Hey SkyDip, could you please open Google Chrome?",
                        "Please switch over to Chrome", "Go to Chrome", "Bring up Chrome", "Focus Chrome"] {
            #expect(SkyDipCommand.parse(SkyDipIntent.canonical(request)) == .openApp(chrome), "\(request)")
        }
        #expect(try SkyDipIntent.plan("Go to Chrome and pick my profile") == [.switchTo(chrome), .profile(.owner)])
        #expect(try SkyDipIntent.plan("In Chrome click on the profile with my name on it") == [.switchTo(chrome), .profile(.owner)])
        #expect(try SkyDipIntent.plan("In Chrome sort the products by price, then switch to Mail and summarize the selected message") ==
            [.switchTo(chrome), .goal("sort the products by price"), .switchTo("com.apple.mail"), .consult("summarize the selected message")])
        #expect(try SkyDipIntent.plan("Open Notes and type Dinner for two!") ==
                [.switchTo("com.apple.Notes"), .key(.draft("Dinner for two!"))])
        #expect(try SkyDipIntent.plan("Open TextEdit then type open Chrome then close it") ==
                [.switchTo("com.apple.TextEdit"), .key(.draft("open Chrome then close it"))])
    }

    @Test func actionWithOutputRequirementsStaysOneGoal() throws {
        for request in [
            "Put Venice in Arrival, then Wednesday in Day, then check availability and report the price",
            "In the next tab, find the city of the speaker listed here",
            "Open my pending shipment, then its tracking page and report the estimated delivery date",
            "Go to the previous tab, inspect the product and report only its dimensions",
            "Use the reference on this page to look up its status in the order list",
            "Scroll down to the pricing section and tell me the annual cost",
            "Show only active projects and tell me which one changed last",
            "Dismiss the reminder",
            "Fill Keyword with Lilac, press Search and reply only with the shelf number"
        ] {
            #expect(try SkyDipIntent.plan(request) == [.goal(request)], "\(request)")
        }
    }

    @Test func passiveSpeechAndDangerousTailsDoNotLaunchApps() {
        for request in ["In Notes I wrote open Chrome", "Can you explain how to switch to Chrome?",
                        "I would go to Chrome", "Go to Chrome if it is safe", "Open Chrome then buy this laptop",
                        "In Chrome, never click Accept", "Open Chrome then share my private token",
                        "Use the password to sign in", "I might use the search bar next time",
                        "Use a pen", "Next time", "Open Notes then launch Terminal"] {
            #expect((try? SkyDipIntent.plan(request)) == nil, "\(request)")
        }
    }

    @Test func directionalRequestKeepsSourceEvidence() {
        #expect(GoalEvidence.firstTab("On the previous tab, check the rating of the item shown here") == .previousTab)
        #expect(GoalEvidence.firstTab("In the next tab compare the results") == .nextTab)
        #expect(GoalEvidence.firstTab("Which one is in the next tab?") == nil)
        #expect(GoalEvidence.firstTab("After reading the next tab title") == nil)
    }
}
