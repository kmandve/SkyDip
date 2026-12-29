import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

struct SkyDipPointingTests {
    private let item = SkyDipCandidate(label: "Rewards", role: "AXButton",
                                      bounds: CGRect(x: 30, y: 20, width: 110, height: 24))

    private func page(_ age: TimeInterval = 0, pid: pid_t = 12, candidates: [SkyDipCandidate]? = nil,
                      marker: String = "Plan A", complete: Bool = true) -> SkyDipView {
        let target = SkyDipTarget(pid: pid, bundleID: "com.apple.Safari", windowTitle: "Sample",
                                  bounds: CGRect(x: 0, y: 0, width: 500, height: 500))
        return SkyDipView(target: target, candidates: candidates ?? [item], pointer: .zero,
                          time: 30 + age, visibleText: [marker], complete: complete)
    }

    @Test func requestToPointDoesNotAuthorizeAnyInput() {
        for text in ["Where is the Rewards button?", "show me where the Rewards button is",
                     "point out the Rewards button", "Show me the Rewards button",
                     "Could you point to the Rewards button?", "highlight the Rewards button"] {
            let label = ControlHint.request(SkyDipIntent.canonical(text))
            #expect(label == "the Rewards button")
            #expect(SkyDipIntent.matches(label ?? "", in: [item]) == [item])
        }
        for text in ["How do I open Chrome?", "Show me my windows", "show me the lowest price",
                     "Type show me the Rewards button", "Don't click on Rewards", "Click Rewards",
                     "Where is my order?", "show me the Summary window", "Show me all open windows"] {
            #expect(ControlHint.request(text) == nil)
        }
        #expect(ControlHint.request("show me where to click Send") != nil)
        #expect(ControlHint.followUp("do it"))
        #expect(!ControlHint.followUp("do it then pay"))
        #expect(!ControlHint.followUp("can you do it?"))
        #expect(!ControlHint.followUp("yes"))
    }

    @Test func anExactFollowUpRequiresTheSameLiveDocumentAndObject() throws {
        let hint = ControlHint(view: page(), item: item)
        #expect(try hint.resolve(page(1), now: 31) == item)
        var moved = item.bounds
        moved.origin.x += 1
        let other = SkyDipCandidate(label: item.label, role: item.role, bounds: moved)
        for stale in [page(-1), page(16), page(pid: 77), page(marker: "Plan B"), page(complete: false),
                      page(candidates: [item, other]), page(candidates: [other]), page(candidates: [])] {
            #expect(throws: SkyDipBlock.changed) { try hint.resolve(stale, now: 47) }
            #expect(throws: SkyDipBlock.changed) { try hint.resolve(stale, now: 31) }
        }
        #expect(throws: SkyDipBlock.changed) { try hint.resolve(page(), now: 46) }
        #expect(throws: SkyDipBlock.changed) { try hint.resolve(page(), now: 29) }
    }

    @Test func linkReplacementMustInvalidateTheHintEvenAtTheSameLocation() {
        func link(_ suffix: String) -> SkyDipCandidate {
            .init(label: "Agenda", role: "AXLink", bounds: item.bounds,
                  url: URL(string: "https://example.org/" + suffix))
        }
        let old = link("morning")
        let hint = ControlHint(view: page(candidates: [old]), item: old)
        #expect(throws: SkyDipBlock.changed) {
            try hint.resolve(page(1, candidates: [link("evening")]), now: 31)
        }
    }
}
