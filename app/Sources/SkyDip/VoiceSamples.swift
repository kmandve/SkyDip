import Foundation
import MiniSkydiveKit

/// Identifiable voice data is kept entirely separate from the ratings
/// reports. It exists only after explicitly recording a line in Samples.
struct VoiceSample: Codable {
    let id: Int
    let prompt: String
    let audio: Data  // little-endian mono PCM, 16 kHz
    let readyMS: Int

    static func lines(name: String) -> [String] {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let person = clean.isEmpty || clean.count > 60 ? "Robin Miller" : clean
        return [
            "Open Chrome.", "Next tab.", "Close Chrome.",
            "Click on the profile with my name on it.", "Choose \(person).",
            "Switch back to the previous window.", "Show me the settings button.",
            "Scroll down a little.", "Don't open that tab.", "Open Finder and show my downloads.",
            "How do I switch tabs?", "Type the words open Chrome.",
            "Switch to Safari.", "Select the profile called \(person).",
            "Go to the previous tab.", "Open Notes, actually, open Calendar.",
            "Click the link in the latest message.", "Find the lowest price including shipping."
        ]
    }
}

/// A take is staged in memory. Only Save writes a batch. Delete is limited
/// to regular files created by this recorder, never the reports or accounts.
struct VoiceSampleStore {
    let directory: URL
    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SkyDip/VoiceSamples", isDirectory: true)
    }

    private func checked(create: Bool) throws -> URL {
        let files = FileManager.default
        var folder = directory.standardizedFileURL
        if create {
            try files.createDirectory(at: folder, withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o700])
        }
        let attributes = try files.attributesOfItem(atPath: folder.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700,
              folder.resolvingSymlinksInPath().path ==
                  directory.deletingLastPathComponent().deletingLastPathComponent().resolvingSymlinksInPath()
                      .appendingPathComponent(directory.deletingLastPathComponent().lastPathComponent)
                      .appendingPathComponent(directory.lastPathComponent).path
        else { throw SkyDipBlock.invalid }
        if create {
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try folder.setResourceValues(flags)
        }
        return folder
    }

    @discardableResult
    func save(_ samples: [VoiceSample]) throws -> URL {
        guard (1...32).contains(samples.count),
              samples.allSatisfy({ (8_000...256_000).contains($0.audio.count) && $0.audio.count.isMultiple(of: 2)
                  && !$0.prompt.isEmpty && $0.prompt.count <= 140 && (0...30_000).contains($0.readyMS) })
        else { throw SkyDipBlock.invalid }
        let folder = try checked(create: true)
        let file = folder.appendingPathComponent("hold-\(UUID().uuidString).json")
        let data = try JSONEncoder().encode(samples)
        guard FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600])
        else { throw SkyDipBlock.invalid }
        return file
    }

    func saved() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: checked(create: false),
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]).filter {
            let name = $0.deletingPathExtension().lastPathComponent
            guard $0.pathExtension == "json", name.hasPrefix("hold-"),
                  UUID(uuidString: String(name.dropFirst(5))) != nil else { return false }
            let meta = try $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return meta.isRegularFile == true && meta.isSymbolicLink == false
        }
    }

    func erase() throws {
        for path in try saved() { try FileManager.default.removeItem(at: path) }
    }
}
