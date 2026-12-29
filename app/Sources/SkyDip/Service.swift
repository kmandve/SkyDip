import Foundation
import Security

struct SkyError: LocalizedError {
    let message: String
    let retryAfter: Int?
    init(_ text: String, retryAfter: Int? = nil) {
        message = text
        self.retryAfter = retryAfter
    }
    var errorDescription: String? { message }
}

// Only the profile-specific Keychain entry can be used. No import of upstream tokens.
enum Credentials {
    static func query(_ provider: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.github.kmandve.SkyDip." + provider,
         kSecAttrAccount as String: account]
    }
    static func get(_ provider: String, _ account: String) -> String? {
        guard !SkyDipPolicy.localOnly else { return nil }
        var args = query(provider, account)
        args[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(args as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func save(_ key: String, provider: String, account: String) throws {
        guard !SkyDipPolicy.localOnly else { throw SkyError(SkyDipPolicy.blocked) }
        let query = query(provider, account)
        let values = [kSecValueData as String: Data(key.utf8)] as [String: Any]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query.merging(values) { _, new in new }
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(insert as CFDictionary, nil)
        }
        if status != errSecSuccess { throw SkyError("Keychain unavailable. You can keep the key in memory.") }
    }

    /// Provisioning is add-only. Never convert a failed read (locked keychain,
    /// missing permission, transient error) into an update of an existing key.
    static func insertOrVerify(_ access: CloudAccess) throws {
        guard !SkyDipPolicy.localOnly else { throw SkyError(SkyDipPolicy.blocked) }
        let name = access.route.id
        var insert = query(name, CloudAccess.account)
        insert[kSecValueData as String] = Data(access.key.utf8)
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(insert as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem,
              get(name, CloudAccess.account) == access.key else {
            throw SkyError("Couldn’t verify the \(access.route.rawValue) key. Check Keychain or replace it in Settings.")
        }
    }
    static func remove(_ provider: String, _ account: String) throws {
        guard !SkyDipPolicy.localOnly else { throw SkyError(SkyDipPolicy.blocked) }
        let status = SecItemDelete(query(provider, account) as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound { throw SkyError("Could not remove the key.") }
    }
}

typealias JSONObject = [String: Any]

/// A per-launch switch for offline use and qualification. A user can
/// keep their saved enrollment while running with no provider access.
enum SkyDipPolicy {
    static let localOnly = ProcessInfo.processInfo.environment["SKYDIP_LOCAL_ONLY"] == "1"
    static let blocked = "Local only. Provider requests are disabled for this launch."
}

@MainActor
final class Service {
    let localOnly: Bool
    private(set) var providerAttempts = 0
    init(localOnly: Bool = SkyDipPolicy.localOnly) { self.localOnly = localOnly }
    private var child: Process?
    private var stdinPipe: Pipe?
    private var socket: URLSessionWebSocketTask?
    private var session: URLSession?
    private var generation = UUID()
    private var active: UUID?
    private var idle: Task<Void, Never>?

    // No discovery, shared registration, environment key fallback or inherited proxy.
    private func paths() throws -> (URL, URL) {
        let fm = FileManager.default
        let base = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SkyDip")
        if let entry = Bundle.main.resourceURL?.appendingPathComponent("runtime/skydip_service.py"),
           fm.fileExists(atPath: entry.path) {
            let python = base.appendingPathComponent("Runtime/bin/python")
            guard fm.isExecutableFile(atPath: python.path) else { throw SkyError("Run the SkyDip installer to enable the local service.") }
            return (python, entry)
        }
        #if DEBUG
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        return (root.appendingPathComponent(".venv/bin/python"), root.appendingPathComponent("scripts/skydip_service.py"))
        #else
        throw SkyError("Open the built SkyDip.app to use the local service.")
        #endif
    }

    func stop() {
        generation = UUID()
        active = nil
        idle?.cancel()
        idle = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        session?.invalidateAndCancel()
        session = nil
        try? stdinPipe?.fileHandleForWriting.close()
        stdinPipe = nil
        if let child, child.isRunning { child.terminate() }
        child = nil
    }

    private func connect(_ epoch: UUID) async throws -> URLSessionWebSocketTask {
        if let socket, child?.isRunning == true { return socket }
        let (python, entry) = try paths()
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = python
        process.arguments = ["-I", "-B", "-u", entry.path]
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                               "LANG": "en_US.UTF-8"]
        if localOnly || SkyDipPolicy.localOnly { process.environment?["SKYDIP_LOCAL_ONLY"] = "1" }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.currentDirectoryURL = entry.deletingLastPathComponent()
        try process.run()
        child = process
        stdinPipe = input
        let bytes = await Task.detached { output.fileHandleForReading.availableData }.value
        try Task.checkCancellation()
        guard epoch == generation, process.isRunning,
              let info = try JSONSerialization.jsonObject(with: bytes) as? JSONObject,
              info["v"] as? Int == 1, let token = info["token"] as? String, token.count >= 32,
              let port = info["port"] as? Int, (1...65535).contains(port),
              let url = URL(string: "ws://127.0.0.1:\(port)/v1/session") else {
            throw SkyError("The local service did not start.")
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        let transport = URLSession(configuration: configuration)
        let ws = transport.webSocketTask(with: url)
        session = transport
        socket = ws
        ws.maximumMessageSize = 16 * 1024 * 1024
        ws.resume()
        try await ws.send(.string(token))
        let hello = try await receive(ws)
        guard epoch == generation, hello["v"] as? Int == 1, hello["ready"] as? Bool == true,
              hello["drive"] as? Bool == false else { throw SkyError("Local service version mismatch.") }
        return ws
    }

    private func receive(_ ws: URLSessionWebSocketTask) async throws -> JSONObject {
        guard case .string(let str) = try await ws.receive(),
              let object = try JSONSerialization.jsonObject(with: Data(str.utf8)) as? JSONObject else {
            throw SkyError("Invalid response from local service.")
        }
        return object
    }

    func call(_ method: String, _ payload: JSONObject) async throws -> JSONObject {
        if !["reconcile", "mail.inspect", "workbook.inspect", "workbook.preview"].contains(method) {
            providerAttempts += 1
            if localOnly || SkyDipPolicy.localOnly { throw SkyError(SkyDipPolicy.blocked) }
        }
        guard active == nil else { throw SkyError("The local service is busy.") }
        idle?.cancel()
        let epoch = generation, id = UUID()
        active = id
        let timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            guard !Task.isCancelled, self?.active == id else { return }
            self?.stop()
        }
        defer {
            timer.cancel()
            if active == id { active = nil }
        }
        do {
            let ws = try await connect(epoch)
            try Task.checkCancellation()
            let packet: JSONObject = ["v": 1, "id": id.uuidString, "method": method, "payload": payload]
            let data = try await Task.detached { try JSONSerialization.data(withJSONObject: packet) }.value
            guard generation == epoch, !Task.isCancelled else { throw CancellationError() }
            try await ws.send(.data(data))
            let msg = try await receive(ws)
            guard generation == epoch, msg["id"] as? String == id.uuidString else { throw CancellationError() }
            if let err = msg["error"] as? String {
                throw SkyError(err, retryAfter: msg["retry_after"] as? Int)
            }
            guard let result = msg["result"] as? JSONObject else { throw SkyError("Incomplete response.") }
            idle = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 90_000_000_000)
                if !Task.isCancelled && self?.active == nil { self?.stop() }
            }
            return result
        } catch let error as SkyError where error.retryAfter != nil {
            // This is a valid, complete refusal. Reuse the verified session.
            idle = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(90)) } catch { return }
                if self?.active == nil { self?.stop() }
            }
            throw error
        } catch {
            if generation == epoch { stop() }
            throw error
        }
    }
}
