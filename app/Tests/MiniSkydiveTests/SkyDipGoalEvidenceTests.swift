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

    @Test func joinsLabelsOnlyOnUnambiguousWholeValues() {
        let lines = ["Lead designer: June Park", "Engineer: Sam Cruz", "Author: June Park",
                     "Main studio: Marin", "Office: Casey", "Office: Harper",
                     "password: Secret", "Web: https://example.com", "Backup: June Parker"]
        let result = GoalEvidence.relations(lines)
        #expect(result["june park"] == ["Lead designer", "Author"])
        #expect(result["marin"] == ["Main studio"])
        #expect(result["june"] == nil)
        #expect(result["casey"] == nil && result["harper"] == nil)
        #expect(result["secret"] == nil)
    }

    @Test func timeRankingHandlesCrossingMidnightAndTies() {
        let rows = ["Today 01:04 A", "Yesterday 23:59 B", "Today 13:33 C", "Header"]
        let output = GoalEvidence.annotated(rows, for: "Who posted most recently?")
        #expect(output[1].contains("earliest shown") && output[2].contains("latest shown"))
        #expect(GoalEvidence.annotated(rows, for: "What category?") == rows)
        let ties = ["Today 12:01 Test", "Today 12:01 Other", "Today 25:20 not a time"]
        #expect(GoalEvidence.annotated(ties, for: "Choose the newest file") == ties)
    }

    @Test func quantityBoundsMustUseAnExplicitUnitAndGoal() {
        let rows = ["Blue seats 4", "Red fits 6", "Green sleeps 7", "Room 25", "Yellow seats 5–6"]
        let output = GoalEvidence.annotated(rows, for: "Find the smallest table for six guests")
        #expect(output[0].contains("below 6") && output[1].contains("at least 6") && output[2].contains("at least 6"))
        #expect(output[3] == rows[3] && output[4] == rows[4])
        #expect(GoalEvidence.annotated(rows, for: "Find flight six") == rows)
        #expect(GoalEvidence.annotated(rows, for: "Compare tables for 5 or 6 guests") == rows)
    }
}
