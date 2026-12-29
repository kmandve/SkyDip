import AppKit
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

@Suite("SkyDip speech and foreground images")
struct SkyDipPerceptionTests {
    @Test func textIsEnoughForOrdinaryQuestionsButNotVisualTargets() {
        let target = SkyDipTarget(pid: 44, bundleID: "com.apple.Safari", windowTitle: "Trips", bounds: .zero)
        let rows = ["North Trail | open | 14 kilometers", "Bay Loop | restricted | 10 kilometers",
                    "Skyline | open | 24 kilometers", "Select a trail and look over its route before leaving."]
        let text = SkyDipView(target: target, candidates: [], pointer: .zero, visibleText: rows)
        let partial = SkyDipView(target: target, candidates: [], pointer: .zero, visibleText: rows, complete: false)
        #expect(!ScreenPolicy.needsPixels("Which trail is shorter?", view: text))
        #expect(ScreenPolicy.needsPixels("Which trail is shorter?", view: partial))
        #expect(ScreenPolicy.needsPixels("Which trail is marked in blue?", view: text))
        #expect(ScreenPolicy.needsPixels("What changed on the chart?", view: text))
        #expect(ScreenPolicy.needsPixels("Find the icon beside this", view: text))
        #expect(ScreenPolicy.needsPixels("How many logos?", view: text))
        #expect(!ScreenPolicy.needsWindow("How do I open Chrome?"))
        #expect(ScreenPolicy.needsWindow("How do I open this?"))
        #expect(ScreenPolicy.needsWindow("Which trail is shorter?"))
    }

    @Test func observationUsesTheSameProtectedAppListAsInput() {
        for bundle in ["com.apple.Terminal", "com.apple.ScriptEditor2", "com.apple.shortcuts",
                       "com.mitchellh.ghostty", "com.agilebits.onepassword7", "com.apple.securityagent"] {
            #expect(SkyVision.isExcluded(bundle, exclusions: ""))
        }
        #expect(!SkyVision.isExcluded("com.google.Chrome", exclusions: ""))
        #expect(SkyVision.isExcluded("com.google.Chrome", exclusions: "a.b, COM.GOOGLE.CHROME"))
    }

    @Test func localeMatchingPrefersTheRequestedRegionAndNeverCrossesScripts() {
        let available = ["en-US", "en-GB", "fr_FR", "zh-Hans"]
        #expect(SkyDipLanguages.match(Locale(identifier: "en_GB"), among: available) == "en-GB")
        #expect(SkyDipLanguages.match(Locale(identifier: "fr-CA"), among: available) == "fr_FR")
        #expect(SkyDipLanguages.match(Locale(identifier: "zh-Hant"), among: available) == nil)
        #expect(SkyDipLanguages.match(Locale(identifier: "it-IT"), among: available) == nil)
    }

    @Test func ocrOnlyUsesAvailableLanguagesAndChoosesDetailedPassWhenNeeded() {
        let fast = ["en-US", "es-ES"]
        let all = fast + ["ja-JP"]
        let english = WindowOCR(preferred: ["en-GB", "en-US"], fast: fast, detailed: all)
        #expect(!english.accurate && english.languages == ["en-US"])
        let japanese = WindowOCR(preferred: ["ja", "es-MX"], fast: fast, detailed: all)
        #expect(japanese.accurate)
        #expect(japanese.languages == ["ja-JP", "es-ES", "en-US"])
        let preview = WindowOCR(preferred: ["ja", "es-MX"], fast: fast, detailed: [])
        #expect(!preview.accurate && preview.languages == ["es-ES", "en-US"])
    }

    @MainActor
    @Test func fasterQuestionEndpointDoesNotShortenActionCorrections() {
        #expect(SkyDipSpeech.pauseFrames(for: "What does this mean?") == 320 * 16)
        #expect(SkyDipSpeech.pauseFrames(for: "What does this mean") == 450 * 16)
        #expect(SkyDipSpeech.pauseFrames(for: "Open Chrome, actually") == 450 * 16)
        #expect(SkyDipSpeech.pauseFrames(for: "Type what time is it?") == 450 * 16)
        #expect(SkyDipSpeech.pauseFrames(for: "Next tab.") == 160 * 16)
        for anchor in ["This.", "there", "HERE", "below", "Above", "That"] {
            #expect(SkyDipSpeechTranscript.refersToPointer(anchor))
        }
        #expect(!SkyDipSpeechTranscript.refersToPointer("therefore"))
    }

    @Test func captureRespectsScaleAndSeparatePreviewBudget() {
        let screen = CGSize(width: 1400, height: 875)
        let retina = SkyVision.captureDimensions(points: screen, scale: 2, maxEdge: 1920)
        #expect(retina.0 == 1920 && retina.1 == 1200)
        let preview = SkyVision.captureDimensions(points: screen, scale: 2, maxEdge: 960)
        #expect(preview.0 == 960 && preview.1 == 600)
        let external = SkyVision.captureDimensions(points: screen, scale: 1, maxEdge: 1920)
        #expect(external.0 == 1400 && external.1 == 874)
    }

    @Test func oneChangedPixelOrAnotherWindowInvalidatesRecognition() throws {
        func frame(_ last: UInt8, window: CGWindowID = 1, pid: pid_t = 1) throws -> Captured {
            let data = Data([1, 2, 3, last])
            let provider = try #require(CGDataProvider(data: data as CFData))
            let image = try #require(CGImage(width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 8,
                bytesPerRow: 2, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            let target = SkyDipTarget(pid: pid, bundleID: "example.app", windowTitle: "List",
                                      bounds: CGRect(x: -10, y: 5, width: 2, height: 2))
            return Captured(image: image, source: target, capturedAt: 1, windowID: window)
        }
        let a = try frame(4)
        let b = try frame(4)
        let changed = try frame(5)
        let window = try frame(4, window: 2)
        let otherApp = try frame(4, pid: 2)
        #expect(a.identicalPixels(to: b))
        #expect(!a.identicalPixels(to: changed))
        #expect(!a.identicalPixels(to: window))
        #expect(!a.identicalPixels(to: otherApp))
    }
}
