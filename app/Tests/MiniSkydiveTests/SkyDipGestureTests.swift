import ApplicationServices
import Foundation
import Testing
@testable import MiniSkydiveKit

@Suite("SkyDip reviewed pointer gestures and shortcuts")
struct SkyDipGestureTests {
    let frame = CGRect(x: -940, y: 42, width: 800, height: 500)
    func window(_ bundle: String = "com.apple.Safari") -> SkyDipTarget {
        SkyDipTarget(pid: 17, bundleID: bundle, windowTitle: "Example", bounds: frame)
    }

    @Test func explicitWindowCoordinates() throws {
        let p = CGPoint(x: 15, y: 90), q = CGPoint(x: 721, y: 405)
        let cases: [(String, SkyDipGesture)] = [
            ("hover at 15,90", .hover(p)), ("Right click at 15, 90", .rightClick(p)),
            ("right-click at 15 90", .rightClick(p)), ("double-click at 15,90", .doubleClick(p)),
            ("Double click at 15, 90", .doubleClick(p)), ("drag from 15, 90 to 721 405", .drag(p, q))
        ]
        for (text, gesture) in cases {
            let parsed = try SkyDipGesture.parse(text)
            #expect(parsed == gesture)
            #expect(gesture.accepts(window()))
            #expect(gesture.detail.contains("15, 90"))
            #expect(SkyDipCommand.parse(text) == nil)
            #expect(try SkyDipStep.steps(text) == [.key(.gesture(gesture))])
        }
        #expect(try SkyDipGesture.parse("never double click at 15, 90") == nil)
        #expect(try SkyDipGesture.parse("press Overview") == nil)
        #expect(try SkyDipGesture.parse("type drag from 15, 90 to 721, 405") == nil)
        for text in ["double click at 1,2 and send", "drag from 1,2 to 1,2", "drag from 3, 2",
                     "right click at ,4", "hover at 0,100001", "hover at -3,1", "hover at 3,,4",
                     "hover at 9, 3, 5", "hover at 3.5,4", "shortcut command q",
                     "shortcut cmd+option+t", "shortcut command v", "press command return",
                     "shortcut cmd shift w", "shortcut command s then run", "shortcut cmd++t"] {
            #expect(throws: SkyDipBlock.self) { try SkyDipGesture.parse(text) }
        }
    }

    @Test func applicationSpecificChords() throws {
        let browser = window(), editor = window("com.apple.TextEdit"), other = window("org.example.Unknown")
        let last = try #require(try SkyDipGesture.parse("shortcut command shift t"))
        #expect(try SkyDipGesture.parse("press CMD+Shift+T") == last)
        #expect(last.detail == "Press Command-Shift-T")
        #expect(last.accepts(browser))
        #expect(!last.accepts(editor))
        for text in ["shortcut command s", "shortcut command w", "press cmd+shift+z", "shortcut cmd+b"] {
            let shortcut = try #require(try SkyDipGesture.parse(text))
            #expect(shortcut.accepts(editor))
            #expect(!shortcut.accepts(browser))
            #expect(!shortcut.accepts(other))
        }
        for app in ["Word", "Microsoft Excel", "Numbers", "Pages", "Keynote"] {
            guard case .openApp(let id) = SkyDipCommand.parse("switch to " + app) else {
                Issue.record("Document editor missing")
                continue
            }
            let save = try #require(try SkyDipGesture.parse("press command s"))
            #expect(save.accepts(window(id)))
        }
    }

    @Test func namedGesturesAreBoundToUnambiguousControls() throws {
        let source = SkyDipCandidate(label: "Roadmap", role: "AXButton", bounds: CGRect(x: -880, y: 102, width: 80, height: 40))
        let destination = SkyDipCandidate(label: "Next week", role: "AXButton", bounds: CGRect(x: -500, y: 202, width: 100, height: 40))
        let items = [source, destination]
        func page(_ visible: [SkyDipCandidate], complete: Bool = true) -> SkyDipView {
            SkyDipView(target: window(), candidates: visible, pointer: source.point, complete: complete)
        }
        for phrase in ["Right click on the Roadmap button", "Double-click Roadmap", "Hover over Roadmap",
                       "Could you right-click here?", "Drag Roadmap to Next week", "Drag from Roadmap onto Next week"] {
            let steps = try #require(try SkyDipIntent.plan(phrase))
            guard steps.count == 1, case .namedGesture(let request) = steps[0] else {
                Issue.record("Expected one gesture for \(phrase)")
                continue
            }
            let bound = try request.resolve(in: page(items))
            #expect(bound.accepts(window()))
            #expect(bound.detail.contains("Roadmap"))
            #expect(bound.detail.contains("100, 80"))
            let moved = SkyDipView(target: window(), candidates: items, pointer: destination.point)
            #expect(try request.resolve(in: moved, originalPointer: source.point) == bound)
            if phrase.hasPrefix("Drag") { #expect(bound.detail.contains("Next week")) }
            #expect(throws: SkyDipBlock.self) { try request.resolve(in: page(items, complete: false)) }
            #expect(throws: SkyDipBlock.self) { try request.resolve(in: page([source] + items)) }
            #expect(throws: SkyDipBlock.self) { try request.resolve(in: page([destination])) }
            let relabeled = SkyDipCandidate(label: "Delete", role: source.role, bounds: source.bounds)
            #expect(throws: SkyDipBlock.self) { try request.resolve(in: page([relabeled, destination])) }
            let shifted = SkyDipCandidate(label: source.label, role: source.role, bounds: source.bounds.offsetBy(dx: 1, dy: 0))
            #expect(try request.resolve(in: page([shifted, destination])) != bound)
        }
        for unsafe in ["Right click Delete", "Double-click the Pay button", "Drag from Roadmap to Trash",
                       "Drag Roadmap to Next week to Tomorrow", "Hover over Password", "Drag Roadmap to Roadmap"] {
            #expect(throws: SkyDipBlock.self) { try SkyDipIntent.plan(unsafe) }
        }
        #expect(try SkyDipIntent.plan("Type right click on Roadmap") == nil)
        #expect(try SkyDipIntent.plan("Don't double-click Roadmap") == nil)
    }

    @Test func rejectBeforeDispatch() async {
        let target = window()
        let input = SkyDipInput(observe: { target }) { _, _, _ in
            Issue.record("Invalid gesture reached dispatch")
            return .unconfirmed
        }
        let gestures: [SkyDipGesture] = [
            .hover(CGPoint(x: CGFloat.nan, y: 40)), .doubleClick(CGPoint(x: 800, y: 100)),
            .rightClick(CGPoint(x: -1, y: 80)), .drag(.zero, CGPoint(x: 12, y: 500)),
            .drag(.zero, .zero), .drag(CGPoint(x: 300, y: CGFloat.infinity), .zero)
        ]
        for gesture in gestures {
            let result = await input.execute(.gesture(gesture), target: target, generation: 0)
            #expect(result.status == .denied)
        }
        let hover = SkyDipGesture.hover(CGPoint(x: 90, y: 120))
        #expect(!hover.accepts(window("com.apple.Terminal")))
        #expect(!hover.accepts(window("com.apple.systempreferences")))
        #expect(!hover.accepts(window("com.1password.1password")))
        input.cancel()
        let result = await input.execute(.gesture(hover), target: target, generation: 0)
        #expect(result.status == .cancelled)
    }

    @Test func uncertainEffectsAreNeverReplayed() async {
        let target = window()
        var calls = 0
        let input = SkyDipInput(observe: { target }) { _, _, _ in
            calls += 1
            return .unconfirmed
        }
        let id = UUID()
        let action = SkyDipCommand.gesture(.doubleClick(CGPoint(x: 120, y: 180)))
        for _ in 0..<2 {
            let result = await input.execute(action, target: target, generation: 0, id: id)
            #expect(result.status == .unknown)
        }
        #expect(calls == 1)
    }

    @Test func onlyAXIdentityAllowsResize() {
        let a = window(), newBounds = frame.insetBy(dx: 12, dy: 8)
        let b = SkyDipTarget(pid: a.pid, bundleID: a.bundleID, windowTitle: a.windowTitle, bounds: newBounds)
        #expect(!a.sameIdentity(as: b))
        let object = AXUIElementCreateApplication(a.pid)
        func target(_ bounds: CGRect) -> SkyDipTarget {
            SkyDipTarget(pid: a.pid, bundleID: a.bundleID, windowTitle: "Example", bounds: bounds, window: object)
        }
        #expect(target(frame).sameIdentity(as: target(newBounds)))
        #expect(!target(frame).sameWindow(as: target(newBounds)))
        #expect(!a.sameIdentity(as: target(frame)))
    }
}
