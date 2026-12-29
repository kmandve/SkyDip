import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

struct SkyDipWindowTests {
    @Test func explicitWindowRequestsStayLocal() throws {
        let chrome = "com.google.Chrome"
        let values: [(String, SkyDipWindowChoice)] = [
            ("Show all my open windows", .list),
            ("Can you switch to the other Chrome window?", .other(chrome)),
            ("Go to the window on my left", .side(.left)),
            ("switch apps", .otherApp),
            ("open the window called Work Trips", .title("work trips")),
            ("switch to the project atlas window", .title("project atlas")),
            ("go back to my last window", .recent),
            ("go back to the window I was just on", .recent),
            ("take me back to the window I was in", .recent),
            ("toggle between windows", .recent),
            ("go back to the app I was just using", .otherApp),
            ("switch to that Chrome window", .title("chrome")),
            ("focus window three", .number(3)),
            ("Bring back my Project Atlas window", .title("project atlas")),
            ("I want the window with the flight itinerary", .title("flight itinerary")),
            ("Switch to the Chrome window with my homework", .appTitle(chrome, "homework")),
            ("Can you take me to my budget?", .title("budget")),
            ("Get me to the window showing concert dates", .title("concert dates")),
            ("Switch back to the window titled Sprint 9", .title("sprint 9")),
            ("Switch to the Fares window in Chrome", .appTitle(chrome, "fares")),
            ("Window 12", .number(12)),
            ("switch back to the previous app", .otherApp)
        ]
        for (input, expected) in values {
            let text = SkyDipIntent.canonical(input)
            #expect(SkyDipCommand.parse(text) == .windows(expected), "\(input)")
        }
        #expect(try SkyDipIntent.plan("Switch to the other Chrome window then go to the next tab") ==
                [.key(.windows(.other(chrome))), .key(.nextTab)])
        #expect(try SkyDipIntent.plan("Switch to the project Atlas window and click on Outline") ==
                [.key(.windows(.title("project atlas"))), .press("Outline")])
        for input in ["Type switch windows", "Close the other window", "How do I switch windows?",
                      "Don't switch windows", "Switch to window two if it's safe", "Switch to the Terminal window",
                      "Show me how to switch to the other window", "Switch windows and delete everything"] {
            if case .windows = SkyDipCommand.parse(SkyDipIntent.canonical(input)) {
                Issue.record("Window activation from \(input)")
            }
        }
    }

    @Test func arbitraryWindowsResolveAcrossDisplaysWithoutGuessing() {
        let chrome = "com.google.Chrome"
        func row(_ pid: Int32, _ title: String, _ x: CGFloat) -> SkyDipWindow {
            .init(target: .init(pid: pid, bundleID: pid == 10 ? chrome : "org.test.Writing",
                               windowTitle: title, bounds: CGRect(x: x, y: 80, width: 800, height: 554)),
                  app: pid == 10 ? "Google Chrome" : "Writing", minimized: false)
        }
        let a = row(10, "Research — Google Chrome", 30)
        let b = row(11, "Project Atlas — notes", -950)
        let c = row(10, "Travel | fares — Google Chrome", 970)
        let items = [a, b, c]
        #expect(SkyDipWindowChoice.other(chrome).choices(items, from: a.target) == [c])
        #expect(SkyDipWindowChoice.side(.left).choices(items, from: a.target) == [b])
        #expect(SkyDipWindowChoice.side(.right).choices(items, from: a.target) == [c])
        #expect(SkyDipWindowChoice.title("project atlas").choices(items, from: c.target) == [b])
        #expect(SkyDipWindowChoice.title("chrome").choices(items, from: b.target) == [a, c])
        #expect(SkyDipWindowChoice.appTitle(chrome, "project atlas").choices(items, from: b.target) == [])
        #expect(SkyDipWindowChoice.appTitle(chrome, "fares").choices(items, from: b.target) == [c])
        #expect(SkyDipWindowChoice.title("travel fares").choices(items, from: a.target) == [c])
        #expect(SkyDipWindowChoice.title("search").choices(items, from: b.target).isEmpty)
        #expect(SkyDipWindowChoice.number(3).choices(items, from: b.target) == [c])
        #expect(SkyDipWindowChoice.number(99).choices(items, from: a.target).isEmpty)
        #expect(SkyDipWindowChoice.otherApp.choices(items, from: a.target) == [b])
        #expect(SkyDipWindowChoice.recent.choices(items, from: b.target) == [a])
        #expect(SkyDipWindowChoice.other(nil).choices(items, from: b.target) == [a, c])
        #expect(SkyDipWindowChoice.title("atlas").choices(items + [row(20, "Atlas map", 220)], from: nil).count == 2)
    }

    @Test @MainActor func aNamedCloseCanReachAnAlreadyOpenAppButNeverLaunchIt() async throws {
        let chrome = "com.google.Chrome"
        let original = SkyDipTarget(pid: 9, bundleID: "com.apple.TextEdit", windowTitle: "Untitled", bounds: .zero)
        let other = SkyDipTarget(pid: 8, bundleID: chrome, windowTitle: "Research", bounds: .zero)
        let row = SkyDipWindow(target: other, app: "Google Chrome", minimized: false)
        var current = original
        var calls = [SkyDipCommand]()
        let input = SkyDipInput(windows: [row], observe: { current }) { action, target, _ in
            calls.append(action)
            if action == .raiseWindow(other), target == original { current = other }
            else if action != .closeWindow(chrome) || target != other { return .stale }
            return .init(.verified, "Verified")
        }
        let desk = Desk(input: input)
        desk.drive = true
        desk.direct = true
        desk.testSurface = { .init(target: $0, candidates: [], pointer: .zero) }
        do {
            _ = try await desk.closeNamed(.closeWindow("com.apple.Safari"), source: original, scope: desk.interaction,
                                          generation: input.generation, pid: original.pid)
            Issue.record("Should not open a missing app to close it")
        } catch { }
        #expect(calls.isEmpty)
        let task = Task { try await desk.closeNamed(.closeWindow(chrome), source: original, scope: desk.interaction,
                                                    generation: input.generation, pid: original.pid) }
        defer { task.cancel(); desk.resolve(false) }
        for _ in 0..<100 where desk.review == nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(desk.review?.impact == .change && desk.review?.details.contains("Research") == true)
        #expect(calls == [.raiseWindow(other)])
        desk.resolve(false)
        _ = try? await task.value
        #expect(calls == [.raiseWindow(other)])
    }

    @Test @MainActor func changeAndUseAnotherWindowWithoutChangingProcesses() async throws {
        let first = SkyDipTarget(pid: 1, bundleID: "com.google.Chrome", windowTitle: "First", bounds: .zero)
        let second = SkyDipTarget(pid: 1, bundleID: first.bundleID, windowTitle: "Other",
                                  bounds: CGRect(x: 12, y: 102, width: 780, height: 360))
        let rows = [first, second].map { SkyDipWindow(target: $0, app: "Google Chrome", minimized: false) }
        var current = first
        var commands = [SkyDipCommand]()
        let input = SkyDipInput(windows: rows, observe: { current }) { action, target, _ in
            commands.append(action)
            if action == .raiseWindow(second), target == first { current = second }
            else if action != .nextTab || target != second { return .stale }
            return .init(.verified, "Done")
        }
        let desk = Desk(input: input)
        desk.drive = true
        desk.testSurface = { .init(target: $0, candidates: [], pointer: .zero) }
        let parsed = try SkyDipIntent.plan("Switch to the other Chrome window then next tab")
        let plan = try #require(parsed)
        _ = try await desk.runSteps(.init(start: first, steps: plan), scope: desk.interaction,
                                    generation: input.generation, pid: first.pid)
        #expect(commands == [.raiseWindow(second), .nextTab])
        #expect(desk.stepsDone.count == 2)
        let offer = WindowOffer(entries: rows, origin: first, pid: first.pid, expires: desk.uptime + 5)
        await #expect(throws: SkyDipBlock.changed) {
            try await desk.switchWindow(.number(1), scope: desk.interaction, generation: input.generation,
                                        pid: first.pid, offer: offer)
        }
        #expect(commands.count == 2)
    }

    @Test @MainActor func modelUsesOnlyOfferedIDsAndLosesCloudAccessAtBoundary() async throws {
        let a = SkyDipTarget(pid: 42, bundleID: "org.example.A", windowTitle: "Two totals", bounds: .zero)
        let b = SkyDipTarget(pid: 43, bundleID: "org.example.B", windowTitle: "Confidential title", bounds: .zero)
        let note = SkyDipWindow(target: b, app: "Notes", minimized: false)
        var active = a
        var actions = [SkyDipCommand]()
        let input = SkyDipInput(windows: [note], observe: { active }) { action, target, _ in
            guard action == .raiseWindow(b), target == a else { return .stale }
            actions.append(action)
            active = b
            return .init(.verified, "Switched to Notes.")
        }
        let desk = Desk(input: input)
        desk.direct = true
        desk.drive = true
        let access = CloudAccess(route: .sail, key: "unused", balance: "1")
        desk.route = .sail
        desk.cloudAccess = access
        desk.consent = true
        desk.taskSharing = .init(scope: desk.interaction, profile: access.id, target: a, images: false, start: desk.uptime)
        desk.testSurface = { .init(target: $0, candidates: [], pointer: .zero,
                                   visibleText: [$0.pid == a.pid ? "Distance: 23" : "Distance: 46"]) }
        desk.syntheticReason = { packet in
            let prompt = try #require(packet["prompt"] as? String)
            if active == a {
                #expect(prompt.contains("otherWindows") && prompt.contains("1 Notes") && !prompt.contains(b.windowTitle))
                return ["answer": #"{"action":"window","id":1}"#]
            }
            #expect(prompt.contains("23") && prompt.contains("46"))
            return ["answer": #"{"action":"answer","text":"Twice as far."}"#]
        }
        let job = SkyDipProgress(start: a, steps: [.goal("Compare this distance with the one in the Notes window")])
        let task = Task { try await desk.runSteps(job, scope: desk.interaction, generation: input.generation, pid: a.pid) }
        defer { task.cancel(); desk.resolve(false) }
        for _ in 0..<100 where desk.review == nil { try await Task.sleep(for: .milliseconds(5)) }
        let review = try #require(desk.review)
        #expect(actions == [.raiseWindow(b)] && desk.taskSharing == nil)
        #expect(review.title.contains("Share") && review.details.contains("46"))
        desk.resolve(true)
        _ = try await task.value
        #expect(desk.answer == "Twice as far.")
        #expect(throws: SkyDipBlock.self) { try SkyDipChoice.decode(#"{"action":"window","id":1,"pid":42}"#) }
        #expect(throws: SkyDipBlock.self) { try SkyDipChoice.decode(#"{"action":"window","id":0}"#) }
    }
}
