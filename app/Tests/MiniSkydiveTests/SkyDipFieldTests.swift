import ApplicationServices
import Foundation
import Testing
@testable import MiniSkydiveKit

@Suite("SkyDip field editing and control readback")
struct SkyDipFieldTests {
    @Test func insertionUsesVisibleUTF16SelectionAndKeepsSurroundingContent() {
        let value = "Tea 🍵 and coffee"
        func edit(_ start: Int, _ length: Int, _ text: String) -> String? {
            SkyDipFieldSnapshot.inserting(text, into: value, selection: NSRange(location: start, length: length))
        }
        #expect(edit(4, 2, "hot") == "Tea hot and coffee")
        #expect(edit(6, 0, " today") == "Tea 🍵 today and coffee")
        #expect(edit(5, 0, "broken") == nil)
        #expect(edit(-1, 0, "missing") == nil)
        #expect(edit(2, Int.max, "overflow") == nil)
        #expect(edit(4, 2, "draft\nreturn") == nil)
        #expect(edit(4, 0, String(repeating: "a", count: 2048)) == nil)
    }

    @Test func unboundWebDraftNeverTouchesARealWindow() async {
        let test = SkyDipTarget(pid: 74, bundleID: "com.google.Chrome", windowTitle: "Test", bounds: bounds)
        let input = SkyDipInput(observe: { Issue.record("No desktop reads"); return nil }) { _, _, _ in
            Issue.record("No input")
            return .unconfirmed
        }
        #expect(await input.prepared(.draft("Text"), in: test, generation: 0) == nil)
        #expect(await input.prepared(.nextTab, in: test, generation: 0) == .nextTab)
    }
    private let bounds = CGRect(x: 10, y: 20, width: 420, height: 300)
    private let field = SkyDipCandidate(label: "Destination", role: "AXTextField",
                                        bounds: CGRect(x: 60, y: 80, width: 200, height: 25))

    @Test func reviewBindsToTheWindowElementAndExactValue() throws {
        let window = SkyDipTarget(pid: 81, bundleID: "org.example.Workspace", windowTitle: "A", bounds: bounds)
        let other = SkyDipTarget(pid: 81, bundleID: "org.example.Workspace", windowTitle: "B", bounds: bounds)
        let first = AXUIElementCreateApplication(81)
        let second = AXUIElementCreateApplication(82)
        let contents = "Café"
        let snapshot = try #require(SkyDipFieldSnapshot(item: field, value: contents, target: window, element: first))
        #expect(snapshot.matches(first, contents))
        #expect(!snapshot.matches(second, contents))
        #expect(!snapshot.matches(first, "Cafe\u{301}"))
        #expect(!snapshot.matches(first, "other value"))
        #expect(!String(describing: snapshot).contains(contents))
        #expect(snapshot.accepts("Changed β", in: window))
        #expect(!snapshot.accepts("Changed β", in: other))
        #expect(!snapshot.accepts("Changed β", in: nil))
        for value in ["", "  ", "multi\nline", "a\u{202e}b", String(repeating: "a", count: 2049)] {
            #expect(!snapshot.accepts(value, in: window))
        }
    }

    @Test func rejectUntrustedReadsBeforeAccessingTheDesktop() async {
        let target = SkyDipTarget(pid: 81, bundleID: "org.example.Workspace", windowTitle: "A", bounds: bounds)
        let excluded = SkyDipTarget(pid: 81, bundleID: "com.apple.Terminal", windowTitle: "A", bounds: bounds)
        let input = SkyDipInput(observe: {
            Issue.record("Unexpected observation")
            return nil
        }) { _, _, _ in
            Issue.record("Unexpected input")
            return .unconfirmed
        }
        let unsafe = [
            SkyDipCandidate(label: "Password", role: "AXTextField", bounds: field.bounds),
            SkyDipCandidate(label: "Code", role: "AXSecureTextField", bounds: field.bounds),
            SkyDipCandidate(label: "Proceed", role: "AXButton", bounds: field.bounds),
            SkyDipCandidate(label: "Destination", role: "AXTextArea", bounds: .zero)
        ]
        for invalid in unsafe {
            let value = await input.fieldSnapshot(invalid, target: target, generation: 0)
            #expect(value == nil)
        }
        let denied = await input.fieldSnapshot(field, target: excluded, generation: 0)
        #expect(denied == nil)
        input.cancel()
        let stale = await input.fieldSnapshot(field, target: target, generation: 0)
        #expect(stale == nil)
    }

    @Test func replacementUsesTheInputQueueAndReceipts() async throws {
        let target = SkyDipTarget(pid: 81, bundleID: "org.example.Workspace", windowTitle: "A", bounds: bounds)
        let snapshot = try #require(SkyDipFieldSnapshot(item: field, value: "Original", target: target,
                                                      element: AXUIElementCreateApplication(81)))
        var calls = 0
        let input = SkyDipInput(observe: { target }) { command, actual, _ in
            #expect(command == .replace(snapshot, "New") && actual == target)
            calls += 1
            return .unconfirmed
        }
        let invalid = await input.execute(.replace(snapshot, "A\nB"), target: target, generation: 0)
        #expect(invalid.status == .denied)
        let receipt = UUID()
        for _ in 0..<2 {
            let result = await input.execute(.replace(snapshot, "New"), target: target, generation: 0, id: receipt)
            #expect(result.status == .unknown)
        }
        input.cancel()
        let cancelled = await input.execute(.replace(snapshot, "New"), target: target, generation: 0)
        #expect(cancelled.status == .cancelled && calls == 1)
    }

    @Test func activationRequiresAChangeOnTheSameControl() {
        func item(_ role: String, _ title: String, _ focused: Bool = false) -> SkyDipControls.Evidence {
            SkyDipControls.Evidence(["AXRole": role as NSString, "AXTitle": title as NSString,
                                     "AXFocused": NSNumber(value: focused), "AXEnabled": NSNumber(value: !focused)])
        }
        for role in ["AXWebArea", "AXWindow", "AXSheet", "AXTextField"] {
            #expect(!item(role, "Page A").changed(to: item(role, "Page B", true)))
        }
        let before = item("AXButton", "Open")
        #expect(!before.changed(to: item("AXButton", "Open", true)))
        #expect(!before.changed(to: item("AXLink", "Opened")))
        #expect(before.changed(to: item("AXButton", "Opened")))
        let collapsed = SkyDipControls.Evidence(["AXRole": "AXLink" as NSString, "AXExpanded": NSNumber(value: false)])
        let expanded = SkyDipControls.Evidence(["AXRole": "AXLink" as NSString, "AXExpanded": NSNumber(value: true)])
        #expect(collapsed.changed(to: expanded))
        #expect(!expanded.changed(to: item("AXLink", "New")))
    }

    @Test func linksVerifyOnlyTheReviewedDestination() throws {
        let address = "https://example.invalid/my-page#agenda"
        let url = try #require(URL(string: address))
        let destination = try #require(SkyDipDestination(url))
        let node = ["AXRole": "AXLink" as NSString]
        let before = SkyDipControls.Evidence(node, destination: destination, document: "https://example.invalid/")
        #expect(before.arrived(at: address))
        #expect(!before.arrived(at: nil))
        #expect(!before.arrived(at: "https://example.invalid/my-page#other"))
        #expect(!before.arrived(at: "https://example.invalid/"))
        let same = SkyDipControls.Evidence(node, destination: destination, document: address)
        #expect(!same.arrived(at: address))
    }
}
