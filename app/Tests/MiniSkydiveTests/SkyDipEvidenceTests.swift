import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

struct SkyDipEvidenceTests {
    private let target = SkyDipTarget(pid: 27, bundleID: "com.apple.Safari", windowTitle: "Look up",
                                     bounds: CGRect(x: 0, y: 0, width: 800, height: 650))
    @Test func referenceMatchesUserInstructionAndField() {
        let query = "Use the inventory ID shown on the label to look up its record."
        let screen = ["Inventory ID: QT-724", "Office: F13"]
        #expect(GoalEvidence.canTransfer("QT-724", field: "Inventory ID", goal: query, lines: screen))
        #expect(!GoalEvidence.canTransfer("QT-72", field: "Inventory ID", goal: query, lines: screen))
        #expect(!GoalEvidence.canTransfer("F13", field: "Inventory ID", goal: query, lines: screen))
        #expect(!GoalEvidence.canTransfer("QT-724", field: "Reference", goal: query, lines: screen))
        #expect(!GoalEvidence.canTransfer("QT-724", field: "Inventory ID", goal: "Read the inventory ID", lines: screen))
        #expect(!GoalEvidence.canTransfer("QT-724", field: "Inventory ID", goal: query, lines: screen + ["Inventory ID: QT-725"]))
        #expect(!GoalEvidence.canTransfer("724123", field: "Access code", goal: "Use the access code", lines: ["Access code: 724123"]))
        #expect(!GoalEvidence.canTransfer("javascript:alert(1)", field: "Inventory ID", goal: query,
                                          lines: ["Inventory ID: javascript:alert(1)"]))
    }

    @Test func historyIsBoundedAndClearedAtAppBoundary() throws {
        var job = SkyDipProgress(start: target, steps: [.switchTo("com.apple.Notes")])
        for i in 0...12 { job.rememberObservation(["Ticket \(i)", String(repeating: "X", count: 300)]) }
        #expect(job.recentObservations.count == 3)
        #expect(job.recentObservations.last?.first == "Ticket 12")
        try job.begin("switch")
        try job.arrived(.init(pid: 44, bundleID: "com.apple.Notes", windowTitle: "", bounds: target.bounds), bundle: "com.apple.Notes")
        #expect(job.recentObservations.isEmpty)
    }

    @Test func identifiersAreNotTransactions() {
        for name in ["Order 375", "Order #ABC-3789", "Order #143"] { #expect(SkyDipInput.safeLabel(name)) }
        for name in ["Order", "Order 2 items", "Order now", "Confirm Order 375", "Delete order #143"] {
            #expect(!SkyDipInput.safeLabel(name))
        }
    }
}
