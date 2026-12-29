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

    @Test func numericRankingHasNoActionAuthority() {
        let rows = ["Meadow seats 12", "Birch seats 4", "Patio seats 8", "Open tables"]
        let request = "Choose the smallest table available for 5 guests"
        #expect(GoalEvidence.orderedFacts(rows, for: request) == ["Patio seats 8", "Meadow seats 12"])
        #expect(GoalEvidence.orderedFacts(rows, for: "Read the labels") == [])
        let costs = ["Apples $2.10 plus $1.15 delivery, in stock", "Oranges $1.90 + $1.00 delivery, out of stock",
                     "Plums $1.99 + $1.20 delivery, available"]
        let goal = "Which available option is cheapest including delivery?"
        let ranked = GoalEvidence.orderedFacts(costs, for: goal)
        #expect(ranked.first?.contains("Plums") == true && ranked.first?.contains("$3.19") == true)
        #expect(ranked.count == 2)
        #expect(GoalEvidence.orderedFacts(costs + ["Cherries €5 + €2 in stock"], for: goal) == [])
        #expect(GoalEvidence.orderedFacts(costs, for: "Which costs most before delivery?") == [])
        #expect(GoalEvidence.orderedFacts(["A 1 plus 2", "B 2 plus 1"], for: goal) == [])
    }

    @Test func linksControlIDsByUniqueNamedRoleAndRejectsGuesswork() {
        let names = ["Author: Jamie Reed", "Reviewer: Nate Holt"]
        let controls = ["Nate Holt", "Jamie Reed"].map { SkyDipCandidate(label: $0, role: "AXButton", bounds: .zero) }
        let offers = [1: SkyDipChoice.Action.choose, 2: .choose]
        let goal = "Open the author's profile"
        #expect(GoalEvidence.namedChoice(goal, controls, lines: names, offered: offers) == 2)
        #expect(GoalEvidence.namedChoice("Open the report", controls, lines: names, offered: offers) == nil)
        #expect(GoalEvidence.namedChoice(goal, controls, lines: names + ["Author: Nate Holt"], offered: offers) == nil)
        #expect(GoalEvidence.namedChoice(goal, controls, lines: names, offered: [1: .choose]) == nil)
        #expect(GoalEvidence.namedChoice("Compare author and reviewer", controls, lines: names, offered: offers) == nil)
    }
}
