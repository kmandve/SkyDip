import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

struct SkyDipNavigationTests {
    @Test func parseOnlyCommittedPaths() throws {
        let examples: [(String, [String], String)] = [
            ("Open Workspace / Team / Details and show me the workspace ID", ["Workspace","Team","Details"], "workspace ID"),
            ("Navigate through Projects → Fall Launch → Resources and read the owner", ["Projects","Fall Launch","Resources"], "owner"),
            ("Go into Devices and then select Headphones, then read the firmware version", ["Devices","Headphones"], "firmware version"),
            ("Find the edition by following Catalog > Essays > Vol. 2", ["Catalog","Essays","Vol. 2"], "edition"),
            ("Look up the artist under Music, then Albums, then Favorites. Only the value", ["Music","Albums","Favorites"], "artist"),
            ("Go to Records then open January then tell me the total", ["Records","January"], "total")
        ]
        for (raw, path, label) in examples {
            let parsed = try #require(SkyDipNavigation.parse(raw))
            #expect(parsed.labels == path)
            #expect(parsed.field == label)
            #expect(try SkyDipIntent.plan(raw) == [.goal(raw)])
        }
        for text in ["Open Chrome and read the price", "How do I open Account / Billing and show me the fees?",
                     "Open Work / Archive and read the count", "Never open Work / Projects and read the title",
                     "Open Work / Delete and read its size", "Open Reports / Team and tell me the password",
                     "Open Reports / Team and read the name then send it", "Open Docs / Work and read the name unless asked",
                     "Type open Team / April and tell me the total", "Go to Work / Team or Home and read its size",
                     "Open Settings / Privacy and disable monitoring", "Open /etc/passwd and read the name",
                     "Open Workspace / Team and read my API key", "Look up my code under Shipping if it arrives"] {
            #expect(SkyDipNavigation.parse(text) == nil, "\(text)")
        }
        let unsafe = "Find the record by following Home → Delete → History"
        #expect(SkyDipIntent.complexSearch(unsafe.lowercased()))
        #expect(throws: SkyDipBlock.unauthorized) { try SkyDipIntent.plan(unsafe) }
    }

    @Test func evidenceIsSpecificAndNeverPlacesAnExtraInput() throws {
        let start = SkyDipTarget(pid: 50, bundleID: "com.apple.Safari", windowTitle: "Test",
                                 bounds: CGRect(x: 0, y: 0, width: 500, height: 400))
        let goal = "Open Research / Materials and show me the batch number"
        var job = SkyDipProgress(start: start, steps: [.goal(goal)])
        #expect(job.steps == [.press("Research"), .press("Materials"), .consult(goal)])
        #expect(StepEvidence.expected(job) == .control("Materials", field: false))
        try job.begin("Research")
        try job.verify(.init(.verified, "Research"))
        #expect(StepEvidence.expected(job) == .labeledValue("batch number"))
        #expect(GoalEvidence.exactAnswer(goal, lines: ["Batch number: T38", "Group number: V1"]) == "T38")
        #expect(GoalEvidence.exactAnswer(goal, lines: ["Batch number: T38", "Batch number: V1"]) == nil)
        #expect(GoalEvidence.exactAnswer(goal, lines: ["Batch number: Use Delete"]) == nil)
    }
}
