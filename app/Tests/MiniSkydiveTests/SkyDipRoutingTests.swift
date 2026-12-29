import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

struct SkyDipRoutingTests {
    let chrome = "com.google.Chrome"

    @Test func naturalActionsWithoutAMode() throws {
        #expect(try SkyDipIntent.plan("Open Chrome and pick the cheapest available option") ==
                [.switchTo(chrome), .goal("choose the cheapest available option")])
        #expect(try SkyDipIntent.plan("Use Chrome to pick the fastest morning train") ==
                [.switchTo(chrome), .goal("choose the fastest morning train")])
        #expect(try SkyDipIntent.plan("In Safari, show the schedule and pick an available seat") ==
                [.switchTo("com.apple.Safari"), .goal("show the schedule and pick an available seat")])
        #expect(try SkyDipIntent.plan("Sort these by date and open the most recent one") ==
                [.goal("Sort these by date and open the most recent one")])
        #expect(try SkyDipIntent.plan("Open Mail and find the newest email from Alex then switch to Notes and summarize it") ==
                [.switchTo("com.apple.mail"), .goal("find the newest email from Alex"),
                 .switchTo("com.apple.Notes"), .consult("summarize it")])
        #expect(try SkyDipIntent.plan("Click on the first available option and tell me the deadline") ==
                [.goal("click the first available option and tell me the deadline")])
        #expect(try SkyDipIntent.plan("Open Chrome and click the profile with my name on it") ==
                [.switchTo(chrome), .profile(.owner)])
        #expect(try SkyDipIntent.plan("click on the settings button") == nil)
        #expect(try SkyDipIntent.plan("Open Chrome") == nil)
        #expect(try SkyDipIntent.plan("next tab") == nil)
        #expect(try SkyDipIntent.plan("open a new tab and focus search") == nil)
    }

    @Test func questionsAndLiteralsHaveNoInputAuthority() {
        for phrase in ["How do I open Chrome?", "Can you explain how to open Notes?", "What does this say?",
                       "Could you tell me what you see?", "Don’t sort anything", "If I say open Chrome, what happens?",
                       "Chrome is a browser", "type the words open Chrome and close Chrome", "Open Terminal",
                       "write the words sort this then open Mail", "click here and then delete everything",
                       "Please do not launch an app", "switch to Safari then run a shell command",
                       "Should I open this link?", "Which is the best way to switch to Safari?"] {
            #expect((try? SkyDipIntent.plan(phrase)) == nil, "\(phrase)")
        }
    }

    @Test func normalizedLabelsAndRoleSpecificMatches() {
        let first = SkyDipCandidate(label: "Settings", role: "AXButton", bounds: .zero)
        let second = SkyDipCandidate(label: "Settings", role: "AXTextField", bounds: .zero)
        let third = SkyDipCandidate(label: "The Settings Button", role: "AXButton", bounds: .zero)
        #expect(SkyDipIntent.matches("the settings button", in: [first, second]) == [first])
        #expect(SkyDipIntent.matches("the settings button", in: [first, second, third]) == [third])
        #expect(SkyDipIntent.matches("settings", in: [first, second]) == [first, second])
        #expect(SkyDipIntent.matches("settings field", in: [first, second]) == [second])
        #expect(SkyDipIntent.matches("the settings link", in: [first, second]) == [])
        #expect(SkyDipIntent.matches("on the settings button", in: [first]) == [first])
        #expect(SkyDipIntent.matches("Share Settings", in: [first]) == [])
    }
}
