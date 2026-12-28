import Testing
import MiniSkydiveKit

@Suite("SkyDip scoped workflows")
struct SkyDipWorkflowTests {
    @Test func boundsAndIntent() {
        #expect(SkyDipWorkflow.parse("Compare these three tabs and list prices.") ==
            .tabs(count: 3, goal: "Compare these three tabs and list prices"))
        #expect(SkyDipWorkflow.parse("Scroll down until Orders") == .seek(down: true, label: "Orders"))
        #expect(SkyDipWorkflow.parse("Use selections to find contradictions") ==
            .selections("Use selections to find contradictions"))
        #expect(SkyDipWorkflow.parse("remember this selection") == .remember)
        #expect(SkyDipWorkflow.parse("forget selections") == .forget)
        for unsafe in ["compare these six tabs", "summarize these 2 tabs?", "scroll up until ",
                       "Don't scroll up until Rome", "scroll down until help then click it", "open everything"] {
            #expect(SkyDipWorkflow.parse(unsafe) == nil)
        }
    }

    @Test func sources() throws {
        var sources = SkyDipSources()
        try sources.add(name: "A", content: "abc🎁def", limit: 6)
        #expect(sources.entries == ["[1] A\nabc [truncated]"])
        #expect(throws: SkyDipBlock.stalled) { try sources.add(name: "A", content: "abc🎁def") }
        #expect(throws: SkyDipBlock.stalled) { try sources.add(name: "A", content: "abc xyz", limit: 3) }
        #expect(sources.entries.count == 1)
        for i in 2...5 { try sources.add(name: "Source \(i)", content: "Text") }
        #expect(throws: SkyDipBlock.limit) { try sources.add(name: "Overflow", content: "Details") }
    }

    @Test func comparisonIsReadOnly() throws {
        #expect(try SkyDipSources.comparisonAnswer(#"{"facts":["A closed","B open"],"answer":"B"}"#) == "B")
        for raw in [#"{"action":"next","facts":"A","answer":"A"}"#,
                    #"{"facts":{},"answer":"A"}"#, #"{"answer":"B"}"#,
                    #"{"facts":["A"],"answer":" "}"#, "not JSON"] {
            #expect(throws: SkyDipBlock.invalid) { try SkyDipSources.comparisonAnswer(raw) }
        }
    }
}
