import AppKit
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

struct SkyDipCursorTests {
    @Test func onlyAuthorizedNativeDispatchProducesAnIndicator() {
        let input = SkyDipInput()
        var observed = [SkyDipDispatch]()
        let point = CGPoint(x: -110, y: 98)
        let permit = SkyDipPermit(owner: input, generation: input.generation, observe: { observed.append($0) })
        var posted = false
        let before = ContinuousClock.now
        #expect(permit.issue(at: point, kind: .press) { posted = true })
        #expect(posted && observed.count == 1)
        #expect(observed.first?.point == point && observed.first?.kind == .press)
        #expect((observed.first?.instant ?? before) >= before)
        input.cancel()
        #expect(!permit.issue(at: point, kind: .drag) { Issue.record("Canceled effect") })
        #expect(observed.count == 1)
    }

    @Test func tracesKeepTimingWithoutRecordingPointerLocation() throws {
        var trace = RequestTrace()
        let id = UUID()
        trace.enqueue(id)
        let first = ContinuousClock.now
        trace.dispatched(UUID(), at: .now)
        #expect(trace.phases[.dispatch] == nil)
        trace.dispatched(id, at: first)
        trace.dispatched(id, at: .now)
        trace.returned(id, .verified)
        trace.finish(.finished)
        trace.dispatched(id, at: .now)
        #expect(trace.phases[.dispatch] == first)
        let step = try #require(trace.steps.first)
        #expect(step.dispatched == first && step.posts == 2)
    }

    @Test @MainActor func indicatorNeverActivatesAndKeepsItsTipOnTheRequestedScreen() throws {
        let below = CGRect(x: -1440, y: -900, width: 1440, height: 900)
        let above = CGRect(x: 24, y: 900, width: 1470, height: 956)
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let screens = [main, above, below]
        for screen in screens {
            for p in [CGPoint(x: screen.midX, y: screen.midY),
                      CGPoint(x: screen.minX + 3, y: screen.maxY - 5),
                      CGPoint(x: screen.maxX - 1, y: screen.minY + 1)] {
                let quartz = CGPoint(x: p.x, y: main.maxY - p.y)
                let pos = try #require(CursorLayout(quartz: quartz, screens: screens))
                #expect(pos.frame.minX + pos.tip.x == p.x && pos.frame.minY + pos.tip.y == p.y)
                #expect(screen.contains(pos.badge.offsetBy(dx: pos.frame.minX, dy: pos.frame.minY)))
            }
        }
        #expect(CursorLayout(quartz: CGPoint(x: 4000, y: 10), screens: screens) == nil)
        #expect(CursorLayout(quartz: CGPoint(x: CGFloat.nan, y: 10), screens: screens) == nil)
        let pointer = AgentCursor()
        let panel = pointer.panel
        #expect(!panel.isVisible && !panel.canBecomeKey && !panel.canBecomeMain && panel.ignoresMouseEvents)
        #expect(!panel.isOpaque && panel.sharingType == .none)
    }

    @Test @MainActor func interruptionPauseAndOptOutDismissImmediately() {
        let desk = Desk()
        var hides = 0
        desk.hideCursor = { hides += 1 }
        desk.stop()
        #expect(hides == 1)
        desk.showsCursor = false
        #expect(hides >= 2)
        let before = hides
        desk.privacyPause()
        #expect(hides > before)
    }
}
