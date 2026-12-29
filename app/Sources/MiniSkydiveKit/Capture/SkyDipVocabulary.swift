import Foundation
import Speech

/// Small, fixed command vocabulary. No contacts, window titles, personal
/// names, audio, transcripts or other user data go into the compiled files.
enum SkyDipVocabulary {
    static let phrases: [String: Int] = {
        var result = [String: Int]()
        for noun in ["next tab", "previous tab"] {
            for verb in ["", "go to the ", "switch to the ", "move to the ", "back to the "] {
                result[verb + noun] = 60
            }
        }
        for phrase in ["tab", "browser tab", "new tab", "open a tab", "open a new tab",
                       "close tab", "close this tab", "switch tabs", "switch tab", "change tabs",
                       "first tab", "last tab", "reopen the last tab"] {
            result[phrase] = 48
        }
        for phrase in ["next time", "previous time", "this time", "some other time", "time of day",
                       "what time is it", "open a new file", "never mind", "cancel that", "stop now",
                       "my profile", "with my name on it", "the profile", "click on", "the button",
                       "type the words", "write the words", "type the word", "in the search field",
                       "scroll up", "scroll down", "go back", "continue task", "right click", "double click"] {
            result[phrase] = 15
        }
        let common = ["Chrome", "Google Chrome", "Safari", "Mail", "Finder", "Notes", "TextEdit",
                      "Calendar", "Messages", "Music", "Calculator", "Reminders", "Preview"]
        for app in common {
            for action in ["open ", "switch to ", "close ", "launch "] { result[action + app] = 12 }
        }
        for action in ["open Chrome", "close Chrome", "close this tab", "switch tabs", "click", "open", "quit", "type", "send"] {
            for avoid in ["do not ", "don't ", "never "] { result[avoid + action] = 12 }
        }
        return result
    }()

    #if compiler(>=6.2) && canImport(FoundationModels)
    @available(macOS 26.0, *)
    static func prepare(locale: Locale) async throws -> URL {
        let fm = FileManager.default
        let revision = "1"
        guard let base = fm.urls(for: .cachesDirectory, in: .userDomainMask).first,
              locale.identifier.replacingOccurrences(of: "_", with: "-").lowercased() == "en-us"
        else { throw CocoaError(.featureUnsupported) }
        let root = base.appendingPathComponent("io.github.kmandve.SkyDip/Speech/en-US-v" + revision, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let ready = root.appendingPathComponent("commands.bin")
        if valid(ready) { return ready }
        let stage = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        let raw = stage.appendingPathComponent("training.bin")
        let data = SFCustomLanguageModelData(locale: locale, identifier: "io.github.kmandve.SkyDip.Commands", version: revision)
        for (phrase, count) in phrases.sorted(by: { $0.key < $1.key }) {
            data.insert(phraseCount: .init(phrase: phrase, count: count))
        }
        try await data.export(to: raw)
        try Task.checkCancellation()
        let output = stage.appendingPathComponent("commands.bin")
        let configuration = SFSpeechLanguageModel.Configuration(languageModel: output)
        try await SFSpeechLanguageModel.prepareCustomLanguageModel(for: raw, configuration: configuration)
        guard valid(output) else { throw CocoaError(.fileReadCorruptFile) }
        do { try fm.moveItem(at: output, to: ready) }
        catch { if !valid(ready) { throw error } }
        return ready
    }

    private static func valid(_ file: URL) -> Bool {
        guard let resource = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return resource.isRegularFile == true && resource.isSymbolicLink != true && (resource.fileSize ?? 0) > 0
    }
    #endif
}
