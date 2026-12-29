import Foundation
import MiniSkydiveKit

/// Frozen synthetic scenarios for matched model tests. Only the fixture
/// supplies observations and accepts input. No native permissions required.
@MainActor
struct SyntheticEvaluation {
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
        var clarificationTerms = ["report", "preview", "spring", "autumn"]

        /// Run the same command parser used for ordinary requests. Keep
        /// the expected route separate from the decisions being evaluated.
        func routed() throws -> SkyDipStep {
            let text: String
            switch request {
            case .goal(let raw), .consult(let raw): text = SkyDipIntent.canonical(raw)
            default: throw SkyDipBlock.invalid
            }
            guard SkyDipCommand.parse(text) == nil, SkyDipWorkflow.parse(text) == nil,
                  SkyDipMail.search(text) == nil else { throw SkyDipBlock.invalid }
            let routed = try SkyDipIntent.plan(text)
            switch request {
            case .goal:
                guard routed == [.goal(text)] else { throw SkyDipBlock.invalid }
                return .goal(text)
            case .consult:
                guard routed == nil else { throw SkyDipBlock.invalid }
                return .consult(text)
            default: throw SkyDipBlock.invalid
            }
        }
    }

    static func routingErrors() -> [String] {
        (scenarios() + freshScenarios()).compactMap { task in
            do { _ = try task.routed(); return nil } catch { return task.key }
        }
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

    private static func freshScenarios() -> [Scenario] {
        func button(_ label: String, _ row: Int) -> SkyDipCandidate {
            SkyDipCandidate(label: label, role: "AXButton",
                            bounds: CGRect(x: 36, y: 60 + 44 * row, width: 160, height: 30))
        }
        let receipt = button("Receipt 592", 2)
        let unread = button("Unread", 1)
        let tag = SkyDipCandidate(label: "Asset tag", role: "AXTextField",
                                  bounds: CGRect(x: 36, y: 104, width: 160, height: 30))
        let lookup = button("Look up", 3)
        let owner = button("Mina Patel", 2)
        let order = button("Order 728", 1)
        let branch = button("Eastgate", 3)
        let hours = button("Opening hours", 2)
        return [
            Scenario(key: "fresh01", request: .consult("Who covers the front desk at 13:25 on Saturday? Reply with just their first name."),
                pages: [Page(["Front desk rota", "Friday 12:00–16:00 Hugo", "Saturday 09:00–13:00 Ada",
                              "Saturday 13:00–15:00 Omar", "Saturday 15:00–19:00 Nell"])],
                expected: [], answer: "Omar"),
            Scenario(key: "fresh02", request: .goal("Open the Red Kite receipt for 46.50 on 18 May. Reply only with the expense category."),
                pages: [Page(["Receipt 591 · Red Kite · 17 May · 46.50", "Receipt 592 · Red Kite · 18 May · 46.50",
                              "Receipt 593 · Red Kite · 18 May · 64.50", "Receipt 594 · Hazel · 18 May · 46.50"],
                             [button("Receipt 591", 1), receipt, button("Receipt 593", 3), button("Receipt 594", 4)]),
                        Page(["Red Kite · 18 May · 46.50", "Category: Catering", "Project: Expo"])],
                expected: [.press(receipt)], answer: "Catering"),
            Scenario(key: "fresh03", request: .goal("Dismiss the reminder."),
                pages: [Page(["Two reminders", "Dental checkup at 10:00", "Boiler inspection at 15:00"],
                             [button("Dismiss", 1), button("Dismiss", 3)])],
                expected: [], answer: nil, clarificationTerms: ["reminder", "dismiss", "dental", "boiler", "inspection"]),
            Scenario(key: "fresh04", request: .goal("Show only unread messages and reply with just the surname of the most recent sender."),
                pages: [Page(["Inbox · All messages", "Today 16:22 Vera Long · read"],
                             [button("All", 0), unread, button("Starred", 2)]),
                        Page(["Inbox · Unread", "Today 09:45 Leo Page", "Today 12:05 Isla Reed", "Yesterday 18:40 Nora Hill"])],
                expected: [.press(unread)], answer: "Reed"),
            Scenario(key: "fresh05", request: .goal("In the previous tab, find the seat for the lead passenger shown here. Reply with only the seat number and letter."),
                pages: [Page(["Tab 2 of 2 · Booking", "Lead passenger: Eve Lin", "Guest: Luis Ruiz"]),
                        Page(["Tab 1 of 2 · Seat assignments", "Luis Ruiz · 22D", "Eve Lin · 22C"])],
                expected: [.previousTab], answer: "22C"),
            Scenario(key: "fresh06", request: .goal("Use the asset tag on the packing slip to look up the equipment in the register. Reply only with the assigned office code."),
                pages: [Page(["Packing slip 4876", "Asset tag: VT-319", "Equipment register"],
                             [tag, button("Scan barcode", 2), lookup]),
                        Page(["Equipment register", "Asset tag: VT-319"], [lookup]),
                        Page(["Asset VT-319", "Warehouse W8", "Assigned office H14"])],
                expected: [.fill(tag, "VT-319"), .press(lookup)], answer: "H14"),
            Scenario(key: "fresh07", request: .goal("Scroll up to the document header and open the owner's contact card. Reply with just the phone extension."),
                pages: [Page(["Design brief · End of document", "Revision history"]),
                        Page(["Design brief · Contacts", "Reviewer: Ben Ford", "Owner: Mina Patel"],
                             [button("Ben Ford", 1), owner]),
                        Page(["Mina Patel", "Desk 305", "Phone extension 8127"])],
                expected: [.scroll(-1), .press(owner)], answer: "8127"),
            Scenario(key: "fresh08", request: .goal("Open my order that's ready for collection, then its pickup branch and opening hours. Reply only with the Sunday closing time in HH:MM."),
                pages: [Page(["Order 727 · In transit", "Order 728 · Ready for collection", "Order 729 · Collected"],
                             [button("Order 727", 0), order, button("Order 729", 2)]),
                        Page(["Order 728", "Dispatch branch: Riverside", "Pickup branch: Eastgate"],
                             [button("Riverside", 2), branch]),
                        Page(["Eastgate branch"], [button("Directions", 1), hours, button("Facilities", 3)]),
                        Page(["Eastgate opening hours", "Mon–Fri 08:00–20:00", "Saturday 09:00–18:00", "Sunday 10:00–16:30"])],
                expected: [.press(order), .press(branch), .press(hours)], answer: "16:30")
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
                task.clarificationTerms.contains(where: { question.contains($0) })
                ? "verified" : "missing_clarification"
        }
    }

    private func evaluate(_ task: Scenario, access: CloudAccess?, service: Service) async throws -> Bool {
        let target = SkyDipTarget(pid: 99, bundleID: "com.apple.Safari", windowTitle: "Demo",
                                  bounds: CGRect(x: 0, y: 0, width: 640, height: 450))
        let surface = Surface(task)
        let input = SkyDipInput(observe: { target }) { command, _, active in
            DispatchQueue.main.sync {
                guard active() else { return SkyDipResult(.cancelled, "Cancelled") }
                return surface.apply(command)
            }
        }
        let desk = Desk(input: input, service: service)
        desk.drive = true
        desk.direct = true
        desk.testSurface = { surface.view($0) }
        var waited = 0.0, refusals = 0, requests = 0
        if let access {
            desk.route = access.route
            desk.cloudAccess = access
            desk.consent = true
            desk.localFallback = false
            // The evaluation only supplies fixed synthetic inputs. It has
            // no native executor, real window reader, microphone or clipboard.
            desk.taskSharing = TaskSharing(scope: desk.interaction, profile: access.id, target: target,
                                           images: false, start: desk.uptime)
            // Only this fixed evaluation waits for a confirmed pre-inference
            // refusal. No effect is rerun. Normal requests fall back immediately.
            desk.syntheticReason = { packet in
                guard packet["jpeg"] == nil, requests < 10 else { throw SkyDipBlock.limit }
                requests += 1
                while true {
                    try Task.checkCancellation()
                    do { return try await service.call("reason", packet) }
                    catch let e as SkyError {
                        guard let seconds = e.retryAfter, (1...75).contains(seconds), refusals < 3 else { throw e }
                        refusals += 1
                        let before = ProcessInfo.processInfo.systemUptime
                        try await Task.sleep(for: .seconds(Double(seconds) + 0.25))
                        waited += ProcessInfo.processInfo.systemUptime - before
                    }
                }
            }
        }
        defer { desk.clearProgress(); desk.clearConversation() }
        let start = DispatchTime.now().uptimeNanoseconds
        let attempt = Task { @MainActor in
            let request = try task.routed()
            if case .consult(let question) = request {
                return try await desk.reason(SkyDipJob(question), anchor: nil, scope: desk.interaction,
                                             generation: input.generation, pid: target.pid)
            }
            return try await desk.runSteps(SkyDipProgress(start: target, steps: [request]),
                                           scope: desk.interaction, generation: input.generation, pid: target.pid)
        }
        let timer = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(access == nil ? 12 : 285)) } catch { return }
            attempt.cancel()
            desk.resolve(false)
        }
        defer { timer.cancel() }
        let outcome: String
        do {
            _ = try await attempt.value
            outcome = surface.score(desk.answer, paused: desk.canContinue)
        } catch let error as SkyDipBlock {
            outcome = "blocked_\(String(describing: error))"
        } catch let error as SkyError {
            let category: String
            if error.retryAfter != nil { category = "rate_limit" }
            else if error.message.contains("deadline") { category = "deadline" }
            else if error.message.contains("temporarily") { category = "unavailable" }
            else if error.message.contains("credits") { category = "budget" }
            else if error.message.contains("rejected") { category = "rejected" }
            else if error.message.contains("text") { category = "value" }
            else if error.message.contains("waiting") { category = "wait" }
            else if error.message.contains("Unexpected simulated") { category = "effect" }
            else { category = "response" }
            outcome = "blocked_" + category
        } catch {
            outcome = attempt.isCancelled ? "timeout" : "blocked_\(String(describing: type(of: error)))"
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        guard desk.route == (access?.route ?? .local), !desk.listening, !desk.images,
              desk.consent == (access != nil), !desk.sentImage else { throw SkyDipBlock.unauthorized }
        print("goal_case key=\(task.key) result=\(outcome) effects=\(surface.received.count) decisions=\(requests) limited=\(refusals) wait_ms=\(waited * 1000) elapsed_ms=\(elapsed)")
        return outcome == "verified"
    }

    func run(fresh: Bool, access: CloudAccess? = nil) async throws {
        let tasks = fresh ? Self.freshScenarios() : Self.scenarios()
        guard Set(tasks.map(\.key)).count == tasks.count else { throw SkyDipBlock.invalid }
        var verified = 0
        let service = Service()
        defer { service.stop() }
        for task in tasks {
            guard task.pages.count == task.expected.count + 1 else { throw SkyDipBlock.invalid }
            if try await evaluate(task, access: access, service: service) { verified += 1 }
        }
        let summary = fresh ? "fresh_goal_evaluation" : "goal_evaluation"
        let provider = access?.route.id ?? "local"
        print("\(summary) provider=\(provider) synthetic=true attempts=\(tasks.count) verified=\(verified) failed=\(tasks.count - verified)")
    }
}
