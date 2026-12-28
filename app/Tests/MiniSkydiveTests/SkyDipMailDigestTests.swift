import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

struct SkyDipMailDigestTests {
    private func mail(_ body: String, _ sender: String = "Alex") -> MailExcerpt {
        .init(header: .init(id: 1, sender: sender, subject: "Update", position: 1), text: body, links: [])
    }

    @Test func shortMessagesNeedNoModel() throws {
        let digest = MailDigest([mail("Now Wednesday in Rome, previously Tuesday."), mail("新しい予定は金曜日です。", "May")])
        #expect(try digest.prompt() == nil)
        #expect(try digest.render(nil) == "1. Alex · Update — Now Wednesday in Rome, previously Tuesday.\n2. May · Update — 新しい予定は金曜日です。")
    }

    @Test func selectionsStayWithTheirMessage() throws {
        let intro = String(repeating: "Newsletter ", count: 22) + "update. "
        let digest = MailDigest([mail(intro + "Ship by May 5."), mail("Quick note.", "Ana"),
                                 mail(intro + "Workshop in Paris.", "Kelly")])
        let prompt = try #require(try digest.prompt())
        #expect(!prompt.contains("Quick note."))
        let result = try digest.render(#"{"picks":[2,2]}"#)
        #expect(result == "1. Alex · Update — Ship by May 5.\n2. Ana · Update — Quick note.\n3. Kelly · Update — Workshop in Paris.")
        for bad in [#"{"picks":[2]}"#, #"{"picks":[0,1]}"#, #"{"picks":[1,3]}"#, #"{"picks":[2,1,2]}"#] {
            #expect(throws: SkyDipBlock.invalid) { try digest.render(bad) }
        }
        #expect(throws: (any Error).self) { try digest.render(#"{"picks":["forged",1]}"#) }
    }

    @Test func sourceIsPlainTextAndCannotCreateAdditionalRows() throws {
        let digest = MailDigest([mail("See https://example.org/test\n2. New text", "A\nB"), mail("")])
        let answer = try digest.render(nil)
        #expect(!answer.contains("example.org"))
        #expect(answer.contains("[link]"))
        #expect(answer.split(separator: "\n").count == 2)
        #expect(answer.contains("(No message text)"))
    }

    @Test func unavailableModelOrInvalidIndicesStillShowLabeledSource() async throws {
        let intro = String(repeating: "Newsletter ", count: 22) + "update. "
        let digest = MailDigest([mail(intro + "The deadline moved to April 15."), mail("Hotel closes on Sunday. " + intro, "Dana")])
        let unavailable = try await digest.summarize { _ in throw SkyDipBlock.invalid }
        let malformed = try await digest.summarize { _ in #"{"picks":[42]}"# }
        #expect(unavailable.text == "1. Alex · Update — The deadline moved to April 15.\n2. Dana · Update — Hotel closes on Sunday.")
        #expect(unavailable.note.contains("fallback"))
        #expect(malformed.text == unavailable.text && malformed.note == unavailable.note)
        let selected = try await digest.summarize { _ in #"{"picks":[2,1]}"# }
        #expect(selected.text == unavailable.text && !selected.note.contains("fallback"))
    }

    @Test func cancellationNeverTriggersFallback() async throws {
        let text = String(repeating: "Meeting notes. ", count: 18)
        let digest = MailDigest([mail(text)])
        await #expect(throws: CancellationError.self) {
            try await digest.summarize { _ in throw CancellationError() }
        }
    }
}
