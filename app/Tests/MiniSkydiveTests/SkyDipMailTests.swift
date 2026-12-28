import Foundation
import Testing
@testable import MiniSkydiveKit

struct SkyDipMailTests {
    let headers = [
        SkyDipEnvelope(id: 1, sender: "Míra Chen", subject: "Project briefing", position: 1),
        SkyDipEnvelope(id: 2, sender: "Alex Rivera", subject: "Project briefing", position: 2),
        SkyDipEnvelope(id: 3, sender: "Mira Chen", subject: "Travel plans", position: 3)
    ]

    @Test func filterByHeaderAndPreserveOrdering() {
        func ids(_ query: String) -> [Int] { SkyDipMail.filter(headers, query: query).map(\.id) }
        #expect(ids("") == [1,2,3])
        #expect(ids("from Mira") == [1,3])
        #expect(ids("From: Mira Chen") == [1,3])
        #expect(ids("Mira briefing") == [1])
        #expect(ids("from Mira about Project BRIEFING") == [1])
        #expect(ids("subject: briefing") == [1,2])
        #expect(ids("from Project") == [])
        #expect(ids("about Mira") == [])
        #expect(ids("from Mira about price") == [])
        #expect(SkyDipMail.search("Search my emails from Mira about briefing") == "from Mira about briefing")
        #expect(SkyDipMail.search("find mail for Alex") == "Alex")
        #expect(SkyDipMail.search("show my inbox") == "")
        #expect(SkyDipMail.search("open email from Alex") == nil)
        #expect(SkyDipMail.search("Don't search mail") == nil)
        #expect(SkyDipMail.search("Search mail?") == nil)
    }

    @Test func visibleHostAndLiteralAddress() throws {
        let target = "https://events.example.org/agenda?day=2&room=East#noon"
        let link = try #require(SkyDipMailLink(label: "bank.example.org", raw: target))
        #expect(link.host == "events.example.org")
        #expect(link.url.absoluteString == target)
        #expect(link.label == "bank.example.org")
        let list = SkyDipMailLink.visible(in: "Try \(target) or \(target) or foo@example.org.")
        #expect(list.count == 1 && list.first?.host == "events.example.org")
    }

    @Test func noInlineActionsOrLocalHosts() {
        for raw in [
            "mailto:user@example.org", "file:///tmp/a", "javascript:alert(1)", "http://example.org/a",
            "https://local/", "https://127.0.0.1/", "https://[::1]/", "https://inbox.local/",
            "https://example.org:8000/", "https://user:pass@example.org/", "https://safe.org@evil.org/",
            "https://example.org/%0d%0aTest", "https://xn--exmple-cua.org/", "https://example.org/logout",
            "https://example.org/delete/5", "https://example.org/a b", "https://example.org\\@other.org/"
        ] { #expect(SkyDipMailLink(label: "Preview", raw: raw) == nil) }
    }
}
