import Darwin
import Foundation
import CryptoKit

@MainActor
protocol SkyDipVoiceChecking: AnyObject {
    func warm()
    func retire(immediate: Bool)
    func decode(_ pcm: Data, reply: @escaping @MainActor (String?) -> Void) -> Bool
}

/// A verifier receives at most one short utterance at once. Keep a warm worker
/// across brief gaps between push-to-talk commands. Never block an audio callback.
@MainActor final class SkyDipVoicePack: SkyDipVoiceChecking {
    static let maxBytes = 8 * 16_000 * 2
    static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/SkyDip/Voice")
    static var bundled: URL? { Bundle.main.resourceURL?.appendingPathComponent("runtime/skydip_voice.py") }
    static var quietRoot: URL { root.deletingLastPathComponent().appendingPathComponent("Quiet") }
    let engine: SkyDipSecondPass
    let vocabulary: String?
    private let worker: VoiceWorker
    private var busy = false
    private(set) var hasDecoded = false
    private var session: UInt64 = 0
    private var idle: Task<Void, Never>?

    init?(root: URL, script: URL?) {
        let files = FileManager.default
        let python = root.appendingPathComponent("venv/bin/python")
        let weights = root.appendingPathComponent("parakeet-v2")
        guard let script, files.isReadableFile(atPath: script.path),
              files.isExecutableFile(atPath: python.path),
              files.isReadableFile(atPath: weights.appendingPathComponent("encoder.int8.weights").path),
              let name = try? String(contentsOf: root.appendingPathComponent(".ready"), encoding: .utf8),
              name == "sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8" else { return nil }
        engine = .parakeet
        vocabulary = nil
        worker = VoiceWorker(executable: python, arguments: ["-I", "-B", script.path, "--serve", weights.path])
    }

    /// Install-time checks cover the source, model and ad hoc signature.
    /// Check the small binary again before use. Never hash a 1.88 GB model
    /// in the microphone path, or pass private spelling hints through argv.
    nonisolated static func validQuietPack(at root: URL) -> Bool {
        let file = FileManager.default
        func owned(_ item: URL, _ folder: Bool = false, maxBytes: Int = .max) -> Bool {
            guard let attrs = try? file.attributesOfItem(atPath: item.path),
                  attrs[.type] as? FileAttributeType == (folder ? .typeDirectory : .typeRegular),
                  ((attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0o777) & 0o077 == 0,
                  (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
                  let size = attrs[.size] as? NSNumber, size.intValue <= maxBytes else { return false }
            return true
        }
        let exe = root.appendingPathComponent("skydip-qwen"), model = root.appendingPathComponent("model")
        let marker = root.appendingPathComponent(".ready")
        guard owned(root, true), owned(model, true), owned(marker, maxBytes: 128),
              owned(exe, maxBytes: 4_194_304), file.isExecutableFile(atPath: exe.path),
              ["model.safetensors", "vocab.json", "merges.txt", "config.json", "generation_config.json"]
                .allSatisfy({ owned(model.appendingPathComponent($0)) }),
              let data = try? Data(contentsOf: exe), let flag = try? String(contentsOf: marker, encoding: .utf8)
        else { return false }
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return flag == "qwen3-asr-0.6b-v1\n\(sha)\n"
    }

    init?(quiet root: URL, vocabulary: String) {
        guard Self.validQuietPack(at: root), !vocabulary.isEmpty,
              vocabulary.utf8.count <= 1024, !vocabulary.utf8.contains(0) else { return nil }
        engine = .qwen
        self.vocabulary = vocabulary
        worker = VoiceWorker(executable: root.appendingPathComponent("skydip-qwen"),
                             arguments: [root.appendingPathComponent("model").path, "--vocabulary"],
                             hints: Data(vocabulary.utf8))
    }

    func warm() {
        idle?.cancel()
        idle = nil
        worker.queue.async { [worker] in _ = worker.launch() }
    }

    func retire(immediate: Bool) {
        idle?.cancel()
        if immediate {
            session &+= 1
            hasDecoded = false
            worker.queue.async { [worker] in worker.shutdown() }
        } else {
            idle = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                self?.retire(immediate: true)
            }
        }
    }

    /// Give a model trained on longer recordings some quiet context at both
    /// edges of a short hold. No extra recording or waiting beyond key-up.
    static func edgeContext(_ pcm: Data) -> Data {
        let before = 160 * 32, after = 120 * 32
        guard pcm.count >= 8000, pcm.count <= maxBytes - before - after else { return pcm }
        var padded = Data(capacity: before + pcm.count + after)
        padded.append(Data(count: before))
        padded.append(pcm)
        padded.append(Data(count: after))
        return padded
    }

    func decode(_ pcm: Data, reply: @escaping @MainActor (String?) -> Void) -> Bool {
        guard !busy, !pcm.isEmpty, pcm.count <= Self.maxBytes else { return false }
        busy = true
        let active = session
        let signal = engine == .qwen ? Self.edgeContext(pcm) : pcm
        worker.queue.async { [self, worker] in
            let text = worker.transcribe(signal)
            DispatchQueue.main.async { [self] in
                self.busy = false
                if self.session == active { self.hasDecoded = text != nil }
                reply(text)
            }
        }
        return true
    }

    deinit {
        idle?.cancel()
        worker.queue.async { [worker] in worker.shutdown() }
    }
}

/// A connected UNIX socket supplies both standard streams. There is no listener
/// or filesystem socket. Per-socket SIGPIPE suppression leaves other processes alone.
/// All mutable I/O state is confined to queue.
private final class VoiceWorker: @unchecked Sendable {
    let queue = DispatchQueue(label: "io.skydip.voice", qos: .userInitiated)
    private let executable: URL
    private let arguments: [String]
    private let hints: Data?
    private var child: Process?
    private var fd: Int32 = -1
    private var retryAfter: TimeInterval = 0

    init(executable: URL, arguments: [String], hints: Data? = nil) {
        self.executable = executable
        self.arguments = arguments
        self.hints = hints
    }

    func launch() -> Bool {
        if child?.isRunning == true { return true }
        shutdown()
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= retryAfter else { return false }
        retryAfter = now + 10
        var pair = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { return false }
        fd = pair[0]
        let channel = FileHandle(fileDescriptor: pair[1], closeOnDealloc: true)
        var yes: Int32 = 1
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0,
              setTimeout(seconds: 5) else { shutdown(); return false }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin", "LC_CTYPE": "UTF-8", "VECLIB_MAXIMUM_THREADS": "4"]
        process.standardInput = channel
        process.standardOutput = channel
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { shutdown(); return false }
        child = process
        try? channel.close()
        guard readFrame() == "READY", setTimeout(seconds: hints == nil ? 1 : 3),
              hints.map(writeFrame) != false else { shutdown(); return false }
        retryAfter = 0
        return true
    }

    private func writeFrame(_ data: Data) -> Bool {
        var size = UInt32(data.count).littleEndian
        return withUnsafeBytes(of: &size) { writeAll($0) } && data.withUnsafeBytes { writeAll($0) }
    }

    func transcribe(_ data: Data) -> String? {
        guard launch() else { return nil }
        guard writeFrame(data), let result = readFrame() else {
            shutdown()
            retryAfter = ProcessInfo.processInfo.systemUptime + 10
            return nil
        }
        return result
    }

    func shutdown() {
        if fd >= 0 { Darwin.close(fd); fd = -1 }
        if child?.isRunning == true { child?.terminate() }
        child = nil
    }

    private func setTimeout(seconds: Int) -> Bool {
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        let length = socklen_t(MemoryLayout<timeval>.size)
        return setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, length) == 0 &&
               setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, length) == 0
    }

    private func writeAll(_ buffer: UnsafeRawBufferPointer) -> Bool {
        guard let bytes = buffer.baseAddress else { return false }
        var offset = 0
        while offset < buffer.count {
            let count = Darwin.write(fd, bytes + offset, buffer.count - offset)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return false }
            offset += count
        }
        return true
    }

    private func readFrame() -> String? {
        var size: UInt32 = 0
        guard withUnsafeMutableBytes(of: &size, { readAll($0) }),
              size.littleEndian <= 4096 else { return nil }
        if size == 0 { return "" }
        var data = Data(count: Int(size.littleEndian))
        guard data.withUnsafeMutableBytes({ readAll($0) }) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func readAll(_ buffer: UnsafeMutableRawBufferPointer) -> Bool {
        guard let bytes = buffer.baseAddress else { return false }
        var offset = 0
        while offset < buffer.count {
            let count = Darwin.read(fd, bytes + offset, buffer.count - offset)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return false }
            offset += count
        }
        return true
    }
}
