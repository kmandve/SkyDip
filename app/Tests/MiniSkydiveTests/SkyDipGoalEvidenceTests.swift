import Foundation
import Testing
@testable import SkyDip
import MiniSkydiveKit

struct SkyDipGoalEvidenceTests {
    @Test func plainNavigationOnly() {
        #expect(GoalEvidence.firstTab("Go to the previous tab, summarize my options") == .previousTab)
        #expect(GoalEvidence.firstTab("Next tab then select March") == .nextTab)
        #expect(GoalEvidence.firstTab("Please scroll down and choose Filter") == nil)
        #expect(GoalEvidence.firstTab("Don't go to the next tab, summarize my options") == nil)
    }

    @Test func readsOnlyOneExactValue() {
        let request = "Find the ticket and give me just the route ID."
        #expect(GoalEvidence.exactAnswer(request, lines: ["Route ID: R-89", "Status: open"]) == "R-89")
        #expect(GoalEvidence.exactAnswer(request, lines: ["Route ID: R-89", "Route ID: R-23"]) == nil)
        #expect(GoalEvidence.exactAnswer(request, lines: ["Route ID: https://example.invalid"]) == nil)
        #expect(GoalEvidence.exactAnswer(request, lines: ["Backup route ID: R-89"]) == nil)
        #expect(GoalEvidence.exactAnswer("return only the passcode", lines: ["Passcode 123"]) == nil)
        #expect(GoalEvidence.exactAnswer("explain the route", lines: ["Route 45"]) == nil)
    }

    @Test func localArithmeticOnlyAnnotatesCompleteSums() {
        let skip = ["10 plus 15%", "$8 + €7", "1 + 2 + 3", "1,234 + 1", "1.01+1", "10 + 3.2.5"]
        #expect(GoalEvidence.sums(skip) == skip)
        #expect(GoalEvidence.sums(["Shipping $10.70 + $0.25"]) == ["Shipping $10.70 + $0.25 [sum $10.95]"])
    }

    @Test func denseViewsKeepImportantEvidence() {
        var lines = (0..<90).map { "Item " + String($0) }
        lines[82] = "Compare subscriptions"
        let ranked = GoalEvidence.prioritized(lines, for: "Explain subscriptions", bytes: 180)
        #expect(ranked.first == "Compare subscriptions")
        #expect(ranked[1] == "Item 81")
        #expect(Set(ranked) == Set(lines))
        #expect(GoalEvidence.prioritized(lines, for: "Explain subscriptions", bytes: 2000) == lines)
    }
}
