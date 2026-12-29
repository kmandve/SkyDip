import Foundation
import Testing
@testable import MiniSkydiveKit

struct SkyDipVocabularyTests {
    @Test func vocabularyIncludesAlternativesAndNegatives() {
        let prompts = SkyDipVocabulary.phrases
        #expect(prompts["next tab"] != nil)
        #expect(prompts["next time"] != nil)
        #expect(prompts["do not close Chrome"] != nil)
        #expect(prompts.keys.allSatisfy { !$0.isEmpty && $0.utf8.count < 96 })
        #expect(prompts.values.allSatisfy { $0 > 0 && $0 <= 100 })
    }

    @Test func transcribedLiteralIsNeverLaunchedOrNormalized() {
        #expect(SkyDipCommand.parse("Type the word open Chrome") == .draft("open Chrome"))
        #expect(SkyDipCommand.parse("Type the words Hello,  world!") == .draft("Hello,  world!"))
        #expect(SkyDipCommand.parse("Type exactly this.") == .draft("exactly this."))
        #expect(SkyDipCommand.parse("Type The quick fox?") == .draft("The quick fox?"))
        #expect(SkyDipCommand.parse(SkyDipIntent.canonical("Please type Hello!")) == .draft("Hello!"))
        if case .draft = SkyDipCommand.parse("type first\nthen next tab") {
            Issue.record("Line breaks should be rejected")
        }
        #expect(SkyDipCommand.parse("next time") == nil)
        #expect(SkyDipCommand.parse("Tied the word open Chrome") == nil)
    }

    @Test func ownerResolutionNeedsExactFamilyAndUniqueTarget() throws {
        let identity = SkyDipIdentity(name: "Keiran Bell")
        #expect(try identity.index(for: .named("Kiran Bell"), among: ["Keiran Bell"]) == 0)
        #expect(try identity.index(for: .named("Kiran Bell"), among: ["Keiran Bell", "Kiran Bell"]) == 1)
        #expect(try identity.index(for: .named("Kiran Ball"), among: ["Keiran Bell"]) == nil)
        #expect(try identity.index(for: .named("Ian Bell"), among: ["Keiran Bell"]) == nil)
        #expect(try identity.index(for: .named("Kiran Bell"), among: ["Kiran", "Keiran"]) == nil)
        #expect(SkyDipProfile.parse("click on the profile with my name it") == .owner)
    }
}
