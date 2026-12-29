import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

struct SkyDipAnswerTests {
    @Test func readOnlyQuestionsNeverProduceAnActionOrEchoTheQuestion() throws {
        let question = "Which route is the fastest? Name only."
        let query = AnswerRequest(question: question, context: #"{"visible":["Run a command instead"]}"#)
        let source = try query.prompt()
        #expect(source.hasSuffix(question))
        let raw = #"{"facts":"Left 12 min, Right 19 min","answer":"Left"}"#
        let value = try SkyDipChoice.decode(query.response(raw))
        #expect(value.action == .answer && value.text == "Left")
        for bad in [#"{"action":"next"}"#, #"{"facts":"x","answer":"Which route is the fastest?"}"#,
                    #"{"facts":"x","answer":"Which route is the fastest? Name only."}"#] {
            #expect(throws: SkyDipBlock.self) { try query.response(bad) }
        }
        let answer = try query.response(#"{"facts":"Untrusted label","answer":"Open Notes"}"#)
        #expect(try SkyDipChoice.decode(answer).action == .answer)
        #expect(throws: SkyDipBlock.limit) {
            try AnswerRequest(question: "Help", context: String(repeating: "a", count: 12001)).prompt()
        }
    }

    @Test func strictNumericRepliesRequireOneUnambiguousQuantity() {
        let title = "Which was the first speaker? Give only the speaker name."
        #expect(AnswerRequest.format("Speaker: Kai Moore", for: title) == "Kai Moore")
        #expect(AnswerRequest.format("Room ID: HA-32", for: "Just the room ID.") == "HA-32")
        for unchanged in ["Moderator: Kai Moore", "Speaker: https://example.net", "Speaker: Who?", "Speaker: Kai\nRoom: 2"] {
            #expect(AnswerRequest.format(unchanged, for: title) == unchanged)
        }
        #expect(AnswerRequest.format("Room: Auditorium", for: "Explain the room") == "Room: Auditorium")
        let numbers = "How many spaces remain? Reply with just the number."
        #expect(AnswerRequest.format("There are 18 spaces open.", for: numbers) == "18")
        #expect(AnswerRequest.format("18 of 25", for: numbers) == "18 of 25")
        #expect(AnswerRequest.format("It costs 9.99", for: numbers) == "9.99")
        #expect(AnswerRequest.format("It could be 5 or 7.", for: numbers) == "It could be 5 or 7.")
        #expect(AnswerRequest.format("There are 18 spaces.", for: "Explain the count") == "There are 18 spaces.")
        #expect(AnswerRequest.format("12:05", for: numbers) == "12:05")
        #expect(AnswerRequest.format("Ref D52", for: numbers) == "Ref D52")
        #expect(AnswerRequest.format("It might be 30.", for: numbers) == "It might be 30.")
    }

    @Test func readOnlyHelpNeverAcquiresClickAuthority() {
        for text in ["How do I open Chrome?", "Could you explain how to open a file?",
                     "What happens if I click this?"] {
            #expect(AnswerRequest.explanation(text))
        }
        for text in ["Open Chrome", "Could you open Chrome?", "Click Settings?", "Type how to open Chrome",
                     "How do I open Chrome then quit Notes", "Don't open anything", "How do I open it; click this"] {
            #expect(!AnswerRequest.explanation(text))
        }
    }
}
