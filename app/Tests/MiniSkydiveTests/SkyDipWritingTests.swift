import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

@MainActor
struct SkyDipWritingTests {
    let target = SkyDipTarget(pid: 42, bundleID: "com.apple.TextEdit", windowTitle: "Unsaved", bounds: .zero)

    @Test func changesAreLiteralAndBoundToOneReview() async throws {
        let desk = Desk()
        desk.direct = true
        let scope = desk.interaction
        let request = Task { try await desk.authorize(.draft("The woods open Chrome"), in: target, scope: scope) }
        defer { desk.resolve(false); request.cancel() }
        for _ in 0..<80 where desk.review == nil { await Task.yield() }
        let item = try #require(desk.review)
        #expect(item.writing?.value == "The woods open Chrome")
        desk.revise("Wrong review", id: UUID())
        #expect(desk.review?.writing?.value == "The woods open Chrome")
        desk.revise(" ", id: item.id)
        #expect(desk.review?.canAccept == false)
        desk.revise("open Chrome\nsend it", id: item.id)
        #expect(desk.review?.canAccept == false)
        desk.resolve(true)
        #expect(desk.review?.id == item.id)
        desk.revise("open Chrome then close it", id: item.id)
        #expect(desk.review?.canAccept == true)
        desk.resolve(true)
        let accepted = try await request.value
        #expect(accepted == .draft("open Chrome then close it"))
        #expect(desk.review == nil)
    }

    @Test func aFieldEditCannotRetargetAnAction() throws {
        let field = SkyDipCandidate(label: "Subject", role: "AXTextField", bounds: .zero)
        let fill = SkyDipCommand.fill(field, "Moon")
        #expect(try fill.edited(to: "Mars 🛰️") == .fill(field, "Mars 🛰️"))
        #expect(throws: SkyDipBlock.self) { try fill.edited(to: String(repeating: "🛰️", count: 1500)) }
        #expect(throws: SkyDipBlock.self) { try SkyDipCommand.nextTab.edited(to: "more") }
    }

    @Test func privacyPauseDiscardsTheEntireEdit() async throws {
        let desk = Desk()
        let scope = desk.interaction
        let task = Task { try await desk.authorize(.draft("Draft"), in: target, scope: scope) }
        defer { desk.resolve(false); task.cancel() }
        for _ in 0..<80 where desk.review == nil { await Task.yield() }
        let item = try #require(desk.review)
        desk.revise("Revised", id: item.id)
        desk.privacyPause()
        #expect(desk.review == nil)
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
