import AppKit
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

struct SkyDipImpactTests {
    @Test func effectsRequireReviewEvenWithDirectControl() {
        for label in ["Send now", "Delete everything", "Empty Trash…", "Move to Bin", "Purge all records",
                      "Erase all data", "Remove from team", "Clear browsing data", "Discard changes", "Save",
                      "Post", "Place order", "Publish changes", "Leave group", "Grant access", "Share report",
                      "buyNow", "Transfer funds", "Unsubscribe", "Merge pull request", "Deactivate account",
                      "Wipe device", "Ｒｅｓｅｔ", "Upload video", "Confirm", "Forward", "Check out"] {
            #expect(SkyDipImpact.classify(label) != nil, "\(label)")
            #expect(!SkyDipInput.safeLabel(label), "\(label)")
        }
        for label in ["Next", "Next page", "View details", "Select", "Order #211", "Project Atlas",
                      "Learn more", "Show fares", "Report 15", "Blue", "Preview", "Search", "Field name"] {
            #expect(SkyDipImpact.classify(label) == nil, "\(label)")
        }
    }

    @Test func oneButtonOrOneFinderMenuItemNeverExecutableProse() {
        #expect(GuardedRequest.parse("Empty my trash") == .trash)
        #expect(GuardedRequest.parse("Empty the Trash") == .trash)
        #expect(GuardedRequest.parse("Click Delete everything") == .button("delete everything"))
        #expect(GuardedRequest.parse("Press Send") == .button("send"))
        for words in ["tell me how to empty trash", "open browser then empty trash", "type send", "don't delete all",
                      "if they arrive empty trash", "click submit and close the app", "click Sign In", "save my password",
                      "Delete everything?", "run rm", "Open Terminal", "click Pay with credit card", "click Send me the OTP"] {
            #expect(GuardedRequest.parse(words) == nil, "\(words)")
        }
    }

    @Test @MainActor func protectedReviewRejectsGenericApprovalAndStaleEvents() async throws {
        let desk = Desk()
        desk.drive = true
        desk.direct = true
        let item = Review(title: "Review", details: "Disposable", accept: "Delete once", impact: .destructive)
        let task = Task { await desk.ask(item) }
        defer { desk.resolve(false); task.cancel() }
        for _ in 0..<80 where desk.review == nil { await Task.yield() }
        desk.resolve(true)
        #expect(desk.review?.id == item.id)
        desk.clickToConfirm(id: UUID(), event: nil)
        desk.clickToConfirm(id: item.id, event: nil)
        #expect(desk.review?.id == item.id)
        desk.privacyPause()
        let accepted = await task.value
        #expect(!accepted)
        #expect(desk.review == nil)
    }
}
