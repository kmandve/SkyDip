import Darwin
import Foundation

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
    private let worker: VoiceWorker
    private var busy = false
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
        worker = VoiceWorker(python: python, script: script, weights: weights)
    }

    func warm() {
        idle?.cancel()
        idle = nil
        worker.queue.async { [worker] in _ = worker.launch() }
    }

    func retire(immediate: Bool) {
        idle?.cancel()
        if immediate {
            worker.queue.async { [worker] in worker.shutdown() }
        } else {
            idle = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                self?.retire(immediate: true)
            }
        }
    }

    func decode(_ pcm: Data, reply: @escaping @MainActor (String?) -> Void) -> Bool {
        guard !busy, !pcm.isEmpty, pcm.count <= Self.maxBytes else { return false }
        busy = true
        worker.queue.async { [self, worker] in
            let text = worker.transcribe(pcm)
            DispatchQueue.main.async { [self] in
                self.busy = false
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
    private let python, script, weights: URL
    private var child: Process?
    private var fd: Int32 = -1
    private var retryAfter: TimeInterval = 0

    init(python: URL, script: URL, weights: URL) {
        self.python = python
        self.script = script
        self.weights = weights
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
        process.executableURL = python
        process.arguments = ["-I", "-B", script.path, "--serve", weights.path]
        process.environment = ["PATH": "/usr/bin:/bin", "LC_CTYPE": "UTF-8"]
        process.standardInput = channel
        process.standardOutput = channel
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { shutdown(); return false }
        child = process
        try? channel.close()
        guard readFrame() == "READY", setTimeout(seconds: 1) else { shutdown(); return false }
        retryAfter = 0
        return true
    }

    func transcribe(_ data: Data) -> String? {
        guard launch() else { return nil }
        var size = UInt32(data.count).littleEndian
        let sent = withUnsafeBytes(of: &size) { writeAll($0) } && data.withUnsafeBytes { writeAll($0) }
        guard sent, let result = readFrame() else {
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
