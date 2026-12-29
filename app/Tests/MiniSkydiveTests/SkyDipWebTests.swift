import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

struct SkyDipWebTests {
    @Test func spokenSitesAndOnlyExplicitWebSearches() throws {
        for phrase in ["Open example.org", "Visit https://example.org/", "Go to example dot org",
                       "Could you take me to Example.org?", "Open up example.org please"] {
            let command = SkyDipCommand.parse(SkyDipIntent.canonical(phrase))
            guard case .web(let request) = command else { Issue.record("Missed \(phrase)"); continue }
            #expect(request.url.absoluteString == "https://example.org/")
            #expect(request.matches("https://example.org"))
            #expect(request.matches("https://www.example.org/"))
            #expect(!request.matches("https://example.org.evil.com"))
            #expect(!request.matches("https://example.org/reset"))
            #expect(!request.matches("https://example.org/?q=oops"))
            #expect(!request.matches("http://example.org"))
        }
        guard case .web(let request) = SkyDipCommand.parse("Search the web for C++ & Swift") else {
            Issue.record("Expected a web search")
            return
        }
        #expect(request.url.absoluteString == "https://www.google.com/search?q=C%2B%2B%20%26%20Swift")
        #expect(request.matches("https://www.google.com/search?q=C%2B%2B+%26+Swift&source=hp"))
        #expect(!request.matches("https://www.google.com/search?q=C%2B%2B+%26+Swift&q=other"))
        #expect(!request.matches("https://www.google.com/other?q=C%2B%2B+%26+Swift"))
        #expect(!request.matches("https://www.google.com/search?q=Swift"))
        #expect(!request.matches("https://www.google.com@bad.example/search?q=C%2B%2B+%26+Swift"))
        let steps = try SkyDipIntent.plan("Open Chrome and search the web for C++ & Swift")
        #expect(steps == [.switchTo("com.google.Chrome"), .key(.web(request))])
        #expect(SkyDipCommand.parse("Go back") == .browserBack)
        #expect(SkyDipCommand.parse("Go forward") == .browserForward)
        #expect(SkyDipCommand.parse("Find project") == .find("project"))
        #expect(SkyDipCommand.parse("Open the red folder. Tell me the label") == nil)
        #expect(SkyDipCommand.parse("Google Chrome") == nil)
    }

    @Test func webNavigationIsNeverInferredFromScreenTextOrArbitrarySchemes() {
        for phrase in ["type open example.org", "can I visit example.org?", "don't go to example.org",
                       "open file:///etc", "open 127.0.0.1", "open server.local", "visit inbox.internal",
                       "open https://a@b.org", "go to a.org:444", "visit example.org/foo", "go to example.org?x=1",
                       "go to example.org/#evil", "visit Ａ.com", "go to http://example.org", "go to foo%2Ecom",
                       "open javascript:alert(1)", "visit example.org and delete", "click link example.org",
                       "search the web for hello\u{202E}world", "search the web for https://private.org",
                       "google my password", "search the web for my api key", "go to 0x7f000001",
                       "search for a name", "go to the next tab", "show me the site example.org"] {
            let canonical = SkyDipIntent.canonical(phrase)
            if case .web = SkyDipCommand.parse(canonical) { Issue.record("Unexpected web authority for \(phrase)") }
        }
    }

    @Test @MainActor func webQueriesAlwaysShowTheirExactDestinationEvenInDirectMode() async throws {
        let target = SkyDipTarget(pid: 92, bundleID: "com.apple.Safari", windowTitle: "Test",
                                  bounds: CGRect(x: 0, y: 0, width: 512, height: 384))
        let command = try #require(SkyDipCommand.parse("Search the web for sandwich recipes"))
        var calls = 0
        let input = SkyDipInput(observe: { target }) { _, _, _ in calls += 1; return .init(.verified, "Search") }
        let desk = Desk(input: input)
        desk.drive = true
        desk.direct = true
        defer { desk.privacyPause() }
        let run = Task { try await desk.runSteps(.init(start: target, steps: [.key(command)]),
                                                scope: desk.interaction, generation: input.generation, pid: target.pid) }
        defer { run.cancel() }
        desk.testSurface = { SkyDipView(target: $0, candidates: [], pointer: .zero) }
        for _ in 0..<100 where desk.review == nil { try await Task.sleep(for: .milliseconds(10)) }
        let review = try #require(desk.review)
        #expect(review.details.contains("sandwich recipes") && review.details.contains("www.google.com"))
        #expect(calls == 0)
        desk.resolve(false)
        _ = try? await run.value
        #expect(calls == 0)
        #expect(!SkyDipInput.allowedApp("com.apple.Notes", for: command))
        #expect(!SkyDipInput.allowedApp("com.apple.finder", for: .browserForward))
    }
}
