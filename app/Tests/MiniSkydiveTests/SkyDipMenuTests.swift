import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

struct SkyDipMenuTests {
    @Test func resolveRealMenuNamesWithoutSynthesizingKeystrokes() {
        for (phrase, group, label) in [
            ("Choose New Folder from the File menu", "file", "new folder"),
            ("Click Zoom In in the View menu", "view", "zoom in"),
            ("Select Spelling from Edit", "edit", "spelling"),
            ("Use the File menu to choose New Document", "file", "new document"),
            ("Choose Save As… from File", "file", "save as"),
            ("Choose Rebuild from the Index menu", "index", "rebuild"),
            ("New note", "file", "new note"),
            ("Zoom out", "view", "zoom out")
        ] {
            let result = SkyDipMenuRequest.parse(SkyDipIntent.canonical(phrase))
            #expect(result?.menu == group && result?.label == label, "\(phrase)")
        }
        for phrase in ["How do I choose New Note from File?", "Don't choose New from File", "choose Login from File",
                       "type choose Save from File", "Choose Authorize from Account", "Choose Paste from Edit",
                       "choose Run from Tools", "Choose Wipe all from Tools then restart", "select Dave from contacts",
                       "click allow from the settings menu", "choose New from Apple", "choose Open from the Services menu",
                       "choose Save from File if approved", "choose Delete from the script menu",
                       "choose Open from file and command a", "Press Command V", "Shortcut command Q",
                       "Click Delete from Files", "Open Chrome", "clear selection", "login"] {
            #expect(SkyDipMenuRequest.parse(SkyDipIntent.canonical(phrase)) == nil, "\(phrase)")
        }
    }

    @Test func oneShotReviewCannotReinterpretTheItem() throws {
        let candidate = try #require(SkyDipMenuRequest.parse("choose New Folder from the File menu"))
        #expect(candidate.matches("New Folder"))
        #expect(!candidate.matches("New Folder with Selection"))
        #expect(!candidate.matches("New Folder (2)"))
        #expect(!candidate.matches("New Folder\n"))
        #expect(!candidate.matches("New Folder / Folder"))
        #expect(!candidate.matches("New Folder…Delete"))
    }
}
