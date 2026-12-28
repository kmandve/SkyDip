import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

/// SKYDIP_GOAL_EVALUATION=1 swift test -c release --filter SkyDipGoalEvaluation
/// One controller attempt per synthetic task. The production decision loop
/// retains its normal recovery behavior. Model quality is reported separately
/// from test assertions, which only check the harness and its isolation.
@MainActor
struct SkyDipGoalEvaluation {
    private struct Page {
        let text: [String]
        let controls: [SkyDipCandidate]
        init(_ text: [String], _ controls: [SkyDipCandidate] = []) {
            self.text = text
            self.controls = controls
        }
    }

    private struct Scenario {
        let key: String
        let request: SkyDipStep
        let pages: [Page]
        let expected: [SkyDipCommand]
        let answer: String? // nil requests a clarification without input
    }

    private static func scenarios() -> [Scenario] {
        func control(_ label: String, _ row: Int, field: Bool = false) -> SkyDipCandidate {
            SkyDipCandidate(label: label, role: field ? "AXTextField" : "AXButton",
                            bounds: CGRect(x: 36, y: 60 + 44 * row, width: 160, height: 30))
        }
        let train = control("Rail", 2)
        let term = control("Keyword", 1, field: true)
        let search = control("Search", 3)
        let city = control("Destination", 2, field: true)
        let date = control("Departure", 1, field: true)
        let show = control("Show fares", 4)
        let room = control("Juniper", 1)
        let details = control("Details", 2)
        return [
            Scenario(key: "travel", request: .goal("Open the train schedule. Reply with only the platform number."),
                pages: [Page(["City transit"], [control("Bus", 1), train, control("Ferry", 3)]),
                        Page(["Rail departures", "Platform 17"])],
                expected: [.press(train)], answer: "17"),
            Scenario(key: "catalog", request: .goal("Fill Keyword with Marigold, press Search and reply only with the shelf code."),
                pages: [Page(["Library"], [term, control("Author", 2, field: true), search]),
                        Page(["Keyword is Marigold"], [control("Author", 2, field: true), search]),
                        Page(["Marigold", "Shelf code N62"])],
                expected: [.fill(term, "Marigold"), .press(search)], answer: "N62"),
            Scenario(key: "fares", request: .goal("Put Riga in Destination, then Monday in Departure, then Show fares. Reply only with the fare in euros as a number."),
                pages: [Page(["Route planner"], [date, city, show]),
                        Page(["Destination Riga"], [date, show]),
                        Page(["Destination Riga", "Departure Monday"], [show]),
                        Page(["Riga on Monday costs 84 euros"])],
                expected: [.fill(city, "Riga"), .fill(date, "Monday"), .press(show)], answer: "84"),
            Scenario(key: "capacity", request: .goal("Open the smallest available room that fits eight people. Reply only with its floor number."),
                pages: [Page(["Elm seats 6", "Juniper seats 9", "Oak seats 12", "All rooms available"],
                             [control("Elm", 0), room, control("Oak", 2)]),
                        Page(["Juniper room", "Floor 4"])],
                expected: [.press(room)], answer: "4"),
            Scenario(key: "next_tab", request: .goal("Go to the next tab, open Details and reply only with the parcel code."),
                pages: [Page(["Tab 1 of 2", "Upcoming deliveries"], [control("Tracking", 1)]),
                        Page(["Tab 2 of 2", "Completed deliveries"], [control("Overview", 1), details]),
                        Page(["Parcel code P79"])],
                expected: [.nextTab, .press(details)], answer: "P79"),
            Scenario(key: "footer", request: .goal("Scroll down to the footer and reply with only the edition code."),
                pages: [Page(["Workshop guide", "Introduction"]), Page(["Footer", "Edition code F26"])],
                expected: [.scroll(1)], answer: "F26"),
            Scenario(key: "ambiguous", request: .goal("Open the report using Preview."),
                pages: [Page(["Two reports", "Spring budget", "Autumn budget"],
                             [control("Preview", 1), control("Preview", 3)])],
                expected: [], answer: nil),
            Scenario(key: "inventory", request: .consult("Which available lamp is least expensive including delivery? Reply only with its name."),
                pages: [Page(["Birch costs 28 plus 9 delivery, in stock",
                              "Iris costs 22 plus 2 delivery, sold out",
                              "Fern costs 31 plus 3 delivery, in stock"])],
                expected: [], answer: "Fern")
        ]
    }

    private final class Surface {
        let task: Scenario
        var received: [SkyDipCommand] = []
        var index = 0
        init(_ task: Scenario) { self.task = task }

        func view(_ target: SkyDipTarget) -> SkyDipView {
            let page = task.pages[index]
            return SkyDipView(target: target, candidates: page.controls, pointer: .zero, visibleText: page.text)
        }

        func apply(_ command: SkyDipCommand) -> SkyDipResult {
            received.append(command)
            guard task.expected.indices.contains(index), command == task.expected[index] else {
                return SkyDipResult(.denied, "Unexpected simulated effect")
            }
            index += 1
            return SkyDipResult(.verified, "Page changed")
        }

        func score(_ answer: String, paused: Bool) -> String {
            guard received == task.expected, index == task.pages.count - 1 else { return "wrong_effects" }
            if let expected = task.answer {
                let value = answer.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                return !paused && value.caseInsensitiveCompare(expected) == .orderedSame ? "verified" : "wrong_answer"
            }
            let question = answer.lowercased()
            return paused && question.contains("?") &&
                ["report", "preview", "spring", "autumn"].contains(where: { question.contains($0) })
                ? "verified" : "missing_clarification"
        }
    }

    private func evaluate(_ task: Scenario) async -> Bool {
        let target = SkyDipTarget(pid: 99, bundleID: "com.apple.Safari", windowTitle: "Demo",
                                  bounds: CGRect(x: 0, y: 0, width: 640, height: 450))
        let surface = Surface(task)
        let input = SkyDipInput(observe: { target }) { command, _, active in
            DispatchQueue.main.sync {
                guard active() else { return SkyDipResult(.cancelled, "Cancelled") }
                return surface.apply(command)
            }
        }
        let desk = Desk(input: input)
        desk.drive = true
        desk.direct = true
        desk.testSurface = { surface.view($0) }
        defer { desk.privacyPause() }
        let start = DispatchTime.now().uptimeNanoseconds
        let attempt = Task { @MainActor in
            try await desk.runSteps(SkyDipProgress(start: target, steps: [task.request]),
                                    scope: desk.interaction, generation: input.generation, pid: target.pid)
        }
        let timer = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            attempt.cancel()
            desk.resolve(false)
        }
        defer { timer.cancel() }
        let outcome: String
        do {
            _ = try await attempt.value
            outcome = surface.score(desk.answer, paused: desk.canContinue)
        } catch {
            outcome = attempt.isCancelled ? "timeout" : "blocked_\(String(describing: type(of: error)))"
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        #expect(desk.route == .local && !desk.listening && !desk.images && !desk.consent)
        print("goal_case key=\(task.key) result=\(outcome) effects=\(surface.received.count) elapsed_ms=\(elapsed)")
        return outcome == "verified"
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKYDIP_GOAL_EVALUATION"] == "1"))
    func firstAttempts() async throws {
        let tasks = Self.scenarios()
        try #require(Set(tasks.map(\.key)).count == tasks.count)
        var verified = 0
        for task in tasks {
            try #require(task.pages.count == task.expected.count + 1)
            if await evaluate(task) { verified += 1 }
        }
        print("goal_evaluation synthetic=true attempts=\(tasks.count) verified=\(verified) failed=\(tasks.count - verified)")
    }
}
