import Foundation
import Testing
import MiniSkydiveKit

struct SkyDipNumbersTests {
    @Test func allowOnlyExplicitReferences() {
        #expect(SkyDipNumbers.index("Choose number two.") == 1)
        #expect(SkyDipNumbers.index("1") == 0)
        for text in ["0", "10", "choose 1?", "do not select 1", "select 3 then 2", "say one"] {
            #expect(SkyDipNumbers.index(text) == nil)
        }
    }

    @Test func expireOnChange() throws {
        let window = SkyDipTarget(pid: 100, bundleID: "com.apple.Safari", windowTitle: "Fixture",
                                  bounds: CGRect(x: -150, y: 10, width: 800, height: 500))
        let rows = [50, 100, 150].map { y in
            SkyDipCandidate(label: "Blue", role: "AXRow", bounds: CGRect(x: -80, y: y, width: 100, height: 30))
        }
        func sample(_ items: [SkyDipCandidate], _ time: Double = 1) -> SkyDipView {
            SkyDipView(target: window, candidates: items, pointer: .zero, time: time)
        }
        let set = try SkyDipNumbers(view: sample(rows), matches: rows, marking: false)
        #expect(try set.resolve(index: 1, fresh: sample(rows, 3)) == rows[1])
        #expect(throws: SkyDipBlock.changed) { try set.resolve(index: 3, fresh: sample(rows)) }
        #expect(throws: SkyDipBlock.changed) { try set.resolve(index: 0, fresh: sample(rows, 17)) }
        #expect(throws: SkyDipBlock.changed) { try set.resolve(index: 0, fresh: sample(Array(rows.reversed()))) }
        let twins = [rows[0], rows[0]]
        #expect(throws: SkyDipBlock.ambiguous) {
            try SkyDipNumbers(view: sample(twins), matches: twins, marking: true)
        }
    }
}
