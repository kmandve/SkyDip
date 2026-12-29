import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

struct SkyDipReadingTests {
    @Test func windowsAndTabsHaveSeparateReadOnlyWorkflows() throws {
        for phrase in ["Compare these two windows and find the best fare", "Summarize both windows",
                       "Compare the open windows", "Compare my Notes and Chrome windows",
                       "What do these three windows have in common?", "Read across my windows"] {
            #expect(ReadingSelection.requested(phrase), "\(phrase)")
        }
        for phrase in ["Don't compare my windows", "Click on both windows", "Next window", "Look at this",
                       "Type compare these windows", "Compare these two tabs", "Summarize this window",
                       "Compare all windows then delete everything", "How do I compare windows?"] {
            #expect(!ReadingSelection.requested(phrase), "\(phrase)")
        }
        let items = [window(1, "Safari"), window(2, "Google Chrome"), window(3, "Notes")]
        var set = try ReadingSelection(goal: "Compare my Chrome and Notes windows", choices: items)
        #expect(set.picked == [1, 2])
        set.toggle(0)
        set.toggle(1)
        #expect(set.selected.map(\.app) == ["Safari", "Notes"])
        set.toggle(2)
        #expect(!set.valid)
        set.toggle(20)
        #expect(!set.valid)
        #expect(throws: SkyDipBlock.ambiguous) {
            _ = try ReadingSelection(goal: "Compare both windows", choices: [items[0]])
        }
    }

    private func window(_ pid: Int32, _ name: String) -> SkyDipWindow {
        let id = SkyDipApplications.resolve(name) ?? "org.test.Document"
        let target = SkyDipTarget(pid: pid, bundleID: id, windowTitle: "Report \(pid)", bounds: .zero)
        return SkyDipWindow(target: target, app: name, minimized: false)
    }

    @MainActor @Test func readOnlyVisitRestoresOriginBeforeCloudPreviewAndRejectsModelActions() async throws {
        let items = [window(11, "Safari"), window(12, "Notes"), window(13, "Calendar")]
        var active = items[0].target
        var actions = [SkyDipCommand]()
        let input = SkyDipInput(windows: items, observe: { active }) { action, target, _ in
            guard case .raiseWindow(let next) = action, target == active,
                  items.prefix(2).contains(where: { $0.target == next }) else { return .stale }
            actions.append(action)
            active = next
            return .init(.verified, "Switched.")
        }
        let desk = Desk(input: input)
        desk.drive = true
        desk.direct = true
        let access = CloudAccess(route: .sail, key: "unused", balance: "1")
        desk.route = .sail
        desk.cloudAccess = access
        desk.consent = true
        desk.testSurface = { window in
            #expect(window.pid != 13)
            return .init(target: window, candidates: [], pointer: .zero,
                         visibleText: [window.pid == 11 ? "Bayside 54" : "Cottage 89"])
        }
        desk.syntheticReason = { _ in ["answer": #"{"action":"choose","id":1}"#] }
        let task = Task { try await desk.compareWindows("Compare both windows", scope: desk.interaction,
                                                       generation: input.generation, pid: items[0].target.pid) }
        defer { desk.resolve(false); task.cancel() }
        for _ in 0..<100 where desk.review == nil { try await Task.sleep(for: .milliseconds(5)) }
        let first = try #require(desk.review?.reading)
        #expect(first.picked == [0, 1] && actions.isEmpty)
        desk.resolve(true)
        for _ in 0..<100 where desk.review == nil { try await Task.sleep(for: .milliseconds(5)) }
        let cloud = try #require(desk.review)
        #expect(active == items[0].target)
        #expect(cloud.details.contains("Bayside 54") && cloud.details.contains("Cottage 89"))
        #expect(!cloud.details.contains("Calendar"))
        desk.resolve(true)
        do {
            _ = try await task.value
            Issue.record("An action was accepted as a read-only answer")
        } catch SkyDipBlock.invalid { }
        #expect(actions == [.raiseWindow(items[1].target), .raiseWindow(items[0].target)])
    }
}
