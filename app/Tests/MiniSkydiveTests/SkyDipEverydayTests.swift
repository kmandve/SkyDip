import AppKit
import Foundation
import Testing
@testable import MiniSkydiveKit

struct SkyDipEverydayTests {
    private let chrome = "com.google.Chrome"

    @MainActor @Test func navigationAlternatives() {
        let phrase = "Switch to the next time."
        let tab = "Switch to the next tab."
        #expect(SkyDipSpeech.preferred(phrase, alternatives: [phrase, tab]) == tab)
        #expect(SkyDipSpeech.preferred(phrase, alternatives: [phrase]) == phrase)
        #expect(SkyDipSpeech.preferred("Don't switch to the next time", alternatives: [phrase, tab]) != tab)
        #expect(SkyDipSpeech.preferred("Close crime", alternatives: ["Close crime", "Close Chrome"]) == "Close crime")
    }

    @Test func conversationalCommands() throws {
        for phrase in ["Can you open Google Chrome, please?", "Could you open up Chrome for me?",
                       "SkyDip, launch Chrome.", "bring Chrome to the front", "Please open Chrome"] {
            #expect(SkyDipCommand.parse(SkyDipIntent.canonical(phrase)) == .openApp(chrome))
        }
        #expect(SkyDipCommand.parse(SkyDipIntent.canonical("Can you switch the tab?")) == .nextTab)
        #expect(SkyDipCommand.parse(SkyDipIntent.canonical("close Chrome")) == .closeWindow(chrome))
        #expect(SkyDipCommand.parse(SkyDipIntent.canonical("quit Google Chrome.")) == .quitApp(chrome))
        #expect(SkyDipCommand.parse(SkyDipIntent.canonical("close this tab")) == .closeTab)
        for value in ["Open Chrome and close Chrome", "Open Chrome, then close Chrome.", "open Chrome then close it"] {
            #expect(try SkyDipStep.steps(SkyDipIntent.canonical(value)) ==
                    [.switchTo(chrome), .key(.closeWindow(chrome))])
        }
        #expect(try SkyDipStep.steps(SkyDipIntent.canonical("Open Chrome and click on the profile with my name on it.")) ==
                [.switchTo(chrome), .profile(.owner)])
        #expect(try SkyDipStep.steps(SkyDipIntent.canonical("Click the profile for Keiran Bell")) ==
                [.profile(.named("Keiran Bell"))])
        #expect(SkyDipIntent.canonical("Click on the blue button") == "click the blue button")
        #expect(SkyDipIntent.canonical("type open Chrome and close Chrome") == "type open Chrome and close Chrome")
        #expect(SkyDipIntent.canonical("type Thank you, please") == "type Thank you, please")
    }

    @Test func noAccidentalLaunchOrTermination() throws {
        for phrase in ["Can you please not open Chrome?", "How do I close Chrome?", "Don’t close Chrome",
                       "Can you explain how to open Chrome?", "Can you open Chrome if it is safe?",
                       "If I say open Chrome what happens?", "Can you open Chrome and delete everything?",
                       "Do not open Chrome and click my profile", "Can you open Terminal?",
                       "He said close Chrome.", "Close Safari and then don't open Chrome"] {
            let value = SkyDipIntent.canonical(phrase)
            switch SkyDipCommand.parse(value) {
            case .openApp, .closeWindow, .quitApp: Issue.record("Unexpected app command for \(phrase)")
            default: break
            }
            #expect((try? SkyDipStep.steps(value)) == nil)
        }
    }

    @Test func profileMatching() throws {
        #expect(ChromePicker.cardName("Open Keiran Bell profile") == "Keiran Bell")
        #expect(ChromePicker.cardName("More actions for Keiran Bell") == nil)
        #expect(ChromePicker.isPicker(URL(string: "chrome://profile-picker/")))
        #expect(!ChromePicker.isPicker(URL(string: "https://profile-picker/")))
        #expect(!ChromePicker.isPicker(URL(string: "chrome://profile-picker.other/")))
        let identity = SkyDipIdentity(name: "Keiran Bell")
        let names = ["Personal", "Keiran Bell", "Kara Bell", "Add"]
        #expect(try identity.index(for: .owner, among: names) == 1)
        #expect(try identity.index(for: .named("Kieran Bell"), among: names) == 1)
        #expect(try identity.index(for: .named("Kara Bell"), among: names) == 2)
        #expect(try identity.index(for: .owner, among: ["Profile, Keiran Bell, Personal", "Work"]) == 0)
        #expect(try identity.index(for: .owner, among: ["Keiran Bellamy", "Other"]) == nil)
        #expect(throws: SkyDipBlock.ambiguous) { try identity.index(for: .owner, among: ["Keiran Bell", "Keiran Bell"]) }
        #expect(try identity.index(for: .owner, among: ["Keiran", "Keiran Smith"]) == nil)
        #expect(try identity.index(for: .owner, among: ["Remove Keiran Bell"]) == nil)
        #expect(try identity.index(for: .named("Kara Bell"), among: ["Keiran Bell"]) == nil)
    }

    @Test func closingRequiresExactForegroundApp() async {
        let target = SkyDipTarget(pid: 12, bundleID: chrome, windowTitle: "A", bounds: CGRect(x: 0,y: 0,width: 100,height: 100))
        var calls = 0
        let gate = SkyDipInput(observe: { target }) { _, _, _ in
            calls += 1
            return .init(.verified, "verified")
        }
        for command in [SkyDipCommand.closeWindow("com.apple.Safari"), .quitApp("com.apple.Safari")] {
            let ignored = await gate.execute(command, target: target, generation: gate.generation)
            #expect(ignored.status == .denied)
        }
        #expect(calls == 0)
        let close = await gate.execute(.closeWindow(chrome), target: target, generation: gate.generation)
        #expect(close.verified && calls == 1)
    }
}
