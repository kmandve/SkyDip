import CoreGraphics
import Foundation
import Testing
@testable import MiniSkydiveKit

@Suite("SkyDip authorized controls")
struct SkyDipControlTests {
    private let bounds = CGRect(x: -1120, y: 80, width: 960, height: 660)
    private let rect = CGRect(x: -930, y: 135, width: 200, height: 30)
    private func window(_ id: String = "org.example.Workspace", pid: pid_t = 71) -> SkyDipTarget {
        SkyDipTarget(pid: pid, bundleID: id, windowTitle: "Fixture", bounds: bounds)
    }
    private func item(_ role: String, _ name: String = "Topic") -> SkyDipCandidate {
        SkyDipCandidate(label: name, role: role, bounds: rect)
    }

    @Test func onlyResolvedControlsReachOrdinaryApps() async {
        for phrase in ["Press Preview", "Click Here", "Fill Topic with blue", "Tap More"] {
            #expect(SkyDipCommand.parse(phrase) == nil)
        }
        let target = window()
        var actions = [SkyDipCommand]()
        let input = SkyDipInput(observe: { target }) { command, actual, active in
            #expect(active() && actual == target)
            actions.append(command)
            return SkyDipResult(.verified, "Observed")
        }
        let commands: [SkyDipCommand] = [
            .press(item("AXButton", "Preview")),
            .press(.init(label: "Details", role: "AXLink", bounds: rect, url: URL(string: "https://example.invalid/"))),
            .press(item("AXDisclosureTriangle", "More")), .press(item("AXPopUpButton", "Font")),
            .focus(item("AXTextArea")), .focus(item("AXTextField")),
            .fill(item("AXTextField"), "Café"), .fill(item("AXTextArea"), "Longer β"),
            .fill(item("AXComboBox"), "Lime"), .tap(item("AXGroup").point, "Here")
        ]
        for command in commands {
            let result = await input.execute(command, target: target, generation: input.generation)
            #expect(result.verified)
        }
        #expect(actions == commands)
    }

    @Test func focusRequiresANamedEditorInTheSameApp() async {
        let target = window()
        let input = SkyDipInput(observe: { target }) { _, _, _ in
            Issue.record("Unresolved focus was dispatched")
            return .unconfirmed
        }
        for control in [item("AXButton"), item("AXWebArea"), item("AXTextField", "Password"),
                        item("AXTextArea", ""), item("AXSecureTextField")] {
            let result = await input.execute(.focus(control), target: target, generation: input.generation)
            #expect(result.status == .denied)
        }
    }

    @Test func dangerousNamesAndSensitiveAppsAreVetoed() async {
        let input = SkyDipInput(observe: {
            Issue.record("Unsafe request reached observation")
            return nil
        }) { _, _, _ in
            Issue.record("Unsafe request reached dispatch")
            return .unconfirmed
        }
        let target = window()
        for name in ["", "  ", "Delete", "Send now", "Purchase", "PAY", "Transfer funds", "Log In",
                     "Ｃｒｅｄｉｔ Card", "Private key", "billingAddress", "Security Code", "CVC", "bank account",
                     "CVV2", "Sign-in", "accountNumber", "Secret", "Secure PIN", "Password", "userName",
                     "URL bar", "Search or enter website name", "Address and search bar", "https://example.invalid",
                     "Open File", "Run shell", "Terminal", "API_Key", "Submit", "Save As", "A\nB"] {
            #expect(!SkyDipInput.safeLabel(name), "Accepted \(name)")
            let commands: [SkyDipCommand] = [
                .tap(item("AXGroup").point, name), .press(item("AXButton", name)), .fill(item("AXTextField", name), "x")
            ]
            for command in commands {
                let result = await input.execute(command, target: target, generation: input.generation)
                #expect(result.status == .denied)
            }
        }
        for id in ["", "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
                   "com.apple.systempreferences", "com.apple.KeychainAccess", "com.1password.1password",
                   "com.bitwarden.desktop", "com.apple.ScriptEditor2", "io.github.kmandve.SkyDip"] {
            let commands: [SkyDipCommand] = [
                .tap(item("AXGroup").point, "Here"), .press(item("AXButton")), .fill(item("AXTextField"), "x")
            ]
            for command in commands {
                let result = await input.execute(command, target: window(id), generation: input.generation)
                #expect(result.status == .denied)
            }
        }
    }

    @Test func linkDestinations() throws {
        let ordinary = try #require(URL(string: "https://example.invalid/help/article"))
        #expect(SkyDipControls.safeLink(ordinary))
        let http = try #require(URL(string: "http://example.invalid:8080/help?topic=agenda#next"))
        #expect(SkyDipControls.safeLink(http))
        for address in ["file:///tmp/document", "javascript:void(0)", "mailto:nobody@example.invalid",
                        "https://example.invalid/account", "https://example.invalid/checkout",
                        "https://name@example.invalid/info", "https://example.invalid@other.invalid/details",
                        "https://example.invalid/#verify", "https://example.invalid/?action=send",
                        "https://example.invalid/%73end", "https://example.invalid/%2573end",
                        "https://example.invalid/go?next=https%3A%2F%2Fother.invalid",
                        "https://example.invalid/sign-in", "https://example.invalid/#unsubscribe",
                        "https://example.invalid:65536", "https://example..invalid/", "https://login.example.invalid",
                        "data:text/plain,payload", "tel:1234", "message:latest", "relative"] {
            let url = try #require(URL(string: address))
            #expect(!SkyDipControls.safeLink(url))
        }
    }

    @Test func rejectInvalidGeometryTextAndRoles() async {
        let target = window()
        let input = SkyDipInput(observe: { target }) { _, _, _ in
            Issue.record("Invalid control dispatched")
            return .unconfirmed
        }
        let outside = SkyDipCandidate(label: "Preview", role: "AXButton", bounds: bounds.offsetBy(dx: 1, dy: 0))
        let zero = SkyDipCandidate(label: "Topic", role: "AXTextField", bounds: .zero)
        let field = item("AXTextField")
        let commands: [SkyDipCommand] = [
            .press(outside), .press(field), .press(item("AXMenuItem")), .fill(item("AXButton"), "x"),
            .press(item("AXLink", "Details")), .press(item("AXRow", "Details")),
            .fill(zero, "x"), .fill(field, ""), .fill(field, " "), .fill(field, "x\u{0}y"),
            .fill(field, "no\rreturn"), .fill(field, String(repeating: "x", count: 2049)),
            .tap(.zero, "Here"), .tap(CGPoint(x: CGFloat.nan, y: 105), "Here"),
            .tap(CGPoint(x: -500, y: CGFloat.infinity), "Here")
        ]
        for command in commands {
            let result = await input.execute(command, target: target, generation: 0)
            #expect(result.status == .denied)
        }
    }

    @Test func staleTargetsCancellationAndUnknownEffectsNeverRepeat() async {
        let target = window()
        var observed = window(pid: 72)
        var calls = 0
        let input = SkyDipInput(observe: { observed }) { _, _, _ in
            calls += 1
            return .unconfirmed
        }
        let commands: [SkyDipCommand] = [
            .press(item("AXButton")), .fill(item("AXTextField"), "x"), .tap(item("AXImage").point, "Here")
        ]
        for command in commands {
            let result = await input.execute(command, target: target, generation: 0)
            #expect(result.status == .denied)
        }
        #expect(calls == 0)
        observed = target
        for command in commands {
            let id = UUID()
            for _ in 0..<2 {
                let result = await input.execute(command, target: target, generation: 0, id: id)
                #expect(result.status == .unknown)
            }
        }
        input.cancel()
        for command in commands {
            let result = await input.execute(command, target: target, generation: 0)
            #expect(result.status == .cancelled)
        }
        #expect(calls == commands.count)
    }
}
