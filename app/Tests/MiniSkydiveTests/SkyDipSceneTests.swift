import Foundation
import Testing
@testable import MiniSkydiveKit

@Suite("SkyDip active window context")
struct SkyDipSceneTests {
    private func snapshot(_ time: TimeInterval, pid: pid_t = 88, title: String = "List",
                          label: String = "Sort") -> SkyDipView {
        let box = CGRect(x: -20, y: 5, width: 100, height: 20)
        let target = SkyDipTarget(pid: pid, bundleID: "org.example", windowTitle: title, bounds: box)
        return SkyDipView(target: target, candidates: [.init(label: label, role: "AXButton", bounds: box)],
                          pointer: .zero, time: time)
    }

    @Test func changesAreShortLivedAndWindowScoped() {
        var scene = SkyDipScene()
        let initial = snapshot(1)
        let current = snapshot(2, label: "Reset")
        scene.observe(initial, text: ["Alpha", "Shared"])
        scene.observe(current, text: ["Beta", "Shared"])
        scene.observe(snapshot(3, label: "Reset"), text: ["Beta", "Shared"])
        scene.observe(snapshot(1.5), text: ["STALE"])
        let context = scene.context(for: initial.target, now: 4)
        #expect(context.contains("2000 ms ago, appeared [Beta · Reset]"))
        #expect(context.contains("disappeared [Alpha · Sort]"))
        #expect(!context.contains("STALE"))
        #expect(scene.context(for: snapshot(4, pid: 99).target, now: 4).isEmpty)
        #expect(scene.context(for: snapshot(4, title: "Another tab").target, now: 4).isEmpty)
        #expect(scene.context(for: initial.target, now: 2).isEmpty)
        #expect(scene.context(for: initial.target, now: 10).isEmpty)
        let next = snapshot(5, title: "Another tab")
        scene.observe(next, text: ["New"])
        #expect(scene.context(for: initial.target, now: 5).isEmpty)
        #expect(!scene.context(for: next.target, now: 5).contains("Beta"))
    }

    @Test func newEvidenceSurvivesACrowdedPage() {
        let first = snapshot(10)
        let shared = (1...45).map { "Unchanged item \($0)" }
        var scene = SkyDipScene()
        scene.observe(first, text: shared + ["Working"])
        #expect(scene.context(for: first.target, now: 10, includeCurrent: false).isEmpty)
        scene.observe(snapshot(10.5), text: shared + ["Finished"])
        let evidence = scene.context(for: first.target, now: 11, includeCurrent: false)
        #expect(evidence == "500 ms ago, appeared [Finished], disappeared [Working]")
        #expect(scene.context(for: first.target, now: 11).hasPrefix(evidence))
    }

    @Test func boundedEvenAcrossManyChangesAndLargeUnicode() {
        let large = String(repeating: "✨", count: 500)
        var scene = SkyDipScene()
        for i in 0..<10 {
            scene.observe(snapshot(Double(i) / 4), text: ["item \(i)"] + (0..<60).map { "\($0) \(large)" })
        }
        let context = scene.context(for: snapshot(3).target, now: 3)
        #expect(context.utf8.count <= 1600)
        #expect(!context.contains("item 5"))
        #expect(context.contains("item 9"))
        #expect(context.split(separator: "\n").count == 4)
    }

    @Test func visionCoordinatesUseQuartzPointsEvenOnSecondaryDisplays() {
        let window = CGRect(x: -980, y: 20, width: 800, height: 600)
        let line = CGRect(x: 0.25, y: 0.75, width: 0.5, height: 0.125)
        #expect(SkyDipScene.quartzBox(line, in: window) == CGRect(x: -780, y: 95, width: 400, height: 75))
        #expect(SkyDipScene.quartzBox(.zero, in: window) == nil)
        #expect(SkyDipScene.quartzBox(line.offsetBy(dx: 0.5, dy: 0), in: window) == nil)
        #expect(SkyDipScene.quartzBox(line, in: .zero) == nil)
    }

    @Test func quietWindowsBackOffButForceAndMotionRefresh() {
        var policy = SkyDipSampling()
        #expect(policy.shouldCapture(at: 1))
        #expect(policy.sampled(at: 1, changed: true, force: false) == true)
        #expect(!policy.shouldCapture(at: 1.05))
        for time in [1.2, 1.4, 1.6] {
            #expect(policy.shouldCapture(at: time))
            #expect(policy.sampled(at: time, changed: false, force: false) == false)
        }
        #expect(!policy.shouldCapture(at: 1.9))
        #expect(policy.shouldCapture(at: 2.5))
        #expect(policy.sampled(at: 2.5, changed: false, force: false) == true)
        #expect(policy.sampled(at: 2.55, changed: false, force: true) == true)
        #expect(policy.sampled(at: 2.60, changed: true, force: false) == true)
        #expect(policy.shouldCapture(at: 2.80))
    }
}
