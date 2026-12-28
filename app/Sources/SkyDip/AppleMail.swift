import AppKit
import MiniSkydiveKit

/// Invoked only after the user initiates and approves a Mail request. Address
/// the existing PID directly. A bundle-ID event could launch Mail after a quit.
/// The only event verbs here are count and get. No user text reaches the request.
enum AppleMail {
    private typealias Descriptor = NSAppleEventDescriptor
    private static let queue = DispatchQueue(label: "SkyDip.Mail.read", qos: .userInitiated)
    private static let maximum = 150
    private static let changed = SkyError("The inbox changed. Refresh the search and choose the message again.")
    private static let malformed = SkyError("Mail returned an unsupported reply. No message was opened.")
    private static let timedOut = SkyError("Mail took too long to respond. Try again when it is ready.")
    private static let notRunning = SkyError("Open Apple Mail and try again.")

    private static func code(_ text: String) -> UInt32 {
        precondition(text.utf8.count == 4)
        return text.utf8.reduce(0) { $0 << 8 | UInt32($1) }
    }

    // Only codes from the built-in Mail dictionary. 'ID  ' is Mail's local
    // integer key, distinct from the RFC Message-ID header.
    private enum Field: String {
        case inbox = "inmb", id = "ID  ", sender = "sndr", subject = "subj", content = "ctnt"
    }

    private static func object(_ type: String, in container: Descriptor,
                               form: String, key: Descriptor) throws -> Descriptor {
        let record = Descriptor.record()
        record.setDescriptor(Descriptor(typeCode: code(type)), forKeyword: code("want"))
        record.setDescriptor(container, forKeyword: code("from"))
        record.setDescriptor(Descriptor(enumCode: code(form)), forKeyword: code("form"))
        record.setDescriptor(key, forKeyword: code("seld"))
        guard let descriptor = record.coerce(toDescriptorType: code("obj ")) else { throw malformed }
        return descriptor
    }

    private static func property(_ field: Field, of container: Descriptor) throws -> Descriptor {
        try object("prop", in: container, form: "prop", key: Descriptor(typeCode: code(field.rawValue)))
    }

    /// A property of a range requests a bounded column in one event. Do not
    /// materialize all messages or ask for the properties record (includes bodies).
    private static func range(_ count: Int, in inbox: Descriptor) throws -> Descriptor {
        guard (1...maximum).contains(count),
              let parent = Descriptor(descriptorType: code("ccnt"), data: Data()) else { throw malformed }
        let span = Descriptor.record()
        for (field, number) in [("star", 1), ("stop", count)] {
            let index = try object("mssg", in: parent, form: "indx", key: Descriptor(int32: Int32(number)))
            span.setDescriptor(index, forKeyword: code(field))
        }
        guard let key = span.coerce(toDescriptorType: code("rang")) else { throw malformed }
        return try object("mssg", in: inbox, form: "rang", key: key)
    }

    private static func integer(_ value: Descriptor) throws -> Int {
        if value.descriptorType == code("long") { return Int(value.int32Value) }
        guard value.descriptorType == code("comp"), value.data.count == 8 else { throw malformed }
        return value.data.withUnsafeBytes { Int($0.loadUnaligned(as: Int64.self)) }
    }

    private static func idDescriptor(_ id: Int) throws -> Descriptor {
        guard id > 0 else { throw changed }
        if let small = Int32(exactly: id) { return Descriptor(int32: small) }
        let bytes = withUnsafeBytes(of: Int64(id)) { Data($0) }
        guard let value = Descriptor(descriptorType: code("comp"), data: bytes) else { throw malformed }
        return value
    }

    private static func text(_ value: Descriptor, limit: Int) throws -> String {
        if value.descriptorType == code("type"), value.typeCodeValue == code("msng") { return "" }
        guard let string = value.stringValue else { throw malformed }
        return String(string.prefix(limit))
    }

    private static func column(_ value: Descriptor, count: Int) throws -> [Descriptor] {
        guard (1...maximum).contains(count) else { throw malformed }
        if count == 1 && value.descriptorType != code("list") { return [value] }
        guard value.descriptorType == code("list"), value.numberOfItems == count else { throw changed }
        return try (1...count).map { index in
            guard let item = value.atIndex(index) else { throw malformed }
            return item
        }
    }

    private static func parse(count: Int, ids: Descriptor, senders: Descriptor,
                              subjects: Descriptor, verified: Descriptor) throws -> [SkyDipEnvelope] {
        let keys = try column(ids, count: count).map(integer)
        let from = try column(senders, count: count)
        let topics = try column(subjects, count: count)
        guard keys.allSatisfy({ $0 > 0 }), Set(keys).count == count,
              try column(verified, count: count).map(integer) == keys else { throw changed }
        return try keys.indices.map { i in
            SkyDipEnvelope(id: keys[i], sender: try text(from[i], limit: 512),
                           subject: try text(topics[i], limit: 1024), position: i + 1)
        }
    }

    /// DispatchQueue keeps synchronous Apple Event delivery off the UI and
    /// cooperative executors. Cancellation closes the gate between every read.
    private final class Request: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        private let end = ProcessInfo.processInfo.systemUptime + 8

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }

        func check() throws {
            lock.lock()
            defer { lock.unlock() }
            if cancelled { throw CancellationError() }
            if ProcessInfo.processInfo.systemUptime >= end { throw timedOut }
        }

        func read(_ item: Descriptor, app: NSRunningApplication,
                  count: Bool = false, plainText: Bool = false) throws -> Descriptor {
            try check()
            guard !app.isTerminated, app.isFinishedLaunching, app.processIdentifier > 0 else { throw notRunning }
            let event = Descriptor(eventClass: code("core"), eventID: code(count ? "cnte" : "getd"),
                                   targetDescriptor: Descriptor(processIdentifier: app.processIdentifier),
                                   returnID: -1, transactionID: 0)
            event.setParam(item, forKeyword: code("----"))
            if count { event.setParam(Descriptor(typeCode: code("mssg")), forKeyword: code("kocl")) }
            if plainText { event.setParam(Descriptor(typeCode: code("utxt")), forKeyword: code("rtyp")) }
            try check()
            let remaining = end - ProcessInfo.processInfo.systemUptime
            guard remaining > 0.05 else { throw timedOut }
            let reply: Descriptor
            do {
                reply = try event.sendEvent(options: [.waitForReply, .neverInteract, .dontRecord],
                                            timeout: min(3, remaining))
            } catch { throw Self.failure(Int((error as NSError).code)) }
            try check()
            if let error = reply.paramDescriptor(forKeyword: code("errn")), error.int32Value != 0 {
                throw Self.failure(Int(error.int32Value))
            }
            guard let data = reply.paramDescriptor(forKeyword: code("----")) else { throw malformed }
            return data
        }

        static func failure(_ status: Int) -> SkyError {
            switch status {
            case -1743, -1744: return SkyError("Allow SkyDip to read Mail under System Settings → Privacy & Security → Automation.")
            case -600, -609: return notRunning
            case -1712: return timedOut
            case -1728, -1719: return changed
            default: return SkyError("Could not read Mail (error \(status)).")
            }
        }
    }

    private static func run<Value: Sendable>(_ operation: @escaping @Sendable (Request, NSRunningApplication) throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        let request = Request()
        let result: Value = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    do {
                        try request.check()
                        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail")
                        guard apps.count == 1, let app = apps.first,
                              app.bundleURL?.standardizedFileURL.path == "/System/Applications/Mail.app"
                        else { throw notRunning }
                        let result = try operation(request, app)
                        try request.check()
                        continuation.resume(returning: result)
                    } catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: { request.cancel() }
        try Task.checkCancellation()
        return result
    }

    static func headers() async throws -> [SkyDipEnvelope] {
        try await run { request, app in
            let inbox = try property(.inbox, of: .null())
            let total = try integer(request.read(inbox, app: app, count: true))
            guard total >= 0 else { throw malformed }
            if total == 0 { return [] }
            let n = min(total, maximum)
            let slice = try range(n, in: inbox)
            func fetch(_ field: Field) throws -> Descriptor {
                try request.read(property(field, of: slice), app: app)
            }
            // Confirm the range has not shifted between column requests.
            let ids = try fetch(.id)
            let senders = try fetch(.sender)
            let subjects = try fetch(.subject)
            return try parse(count: n, ids: ids, senders: senders, subjects: subjects, verified: fetch(.id))
        }
    }

    static func body(_ envelope: SkyDipEnvelope) async throws -> String {
        guard (1...maximum).contains(envelope.position), envelope.id > 0 else { throw changed }
        return try await run { request, app in
            let inbox = try property(.inbox, of: .null())
            let atPosition = try object("mssg", in: inbox, form: "indx", key: Descriptor(int32: Int32(envelope.position)))
            let selected = try object("mssg", in: inbox, form: "ID  ", key: idDescriptor(envelope.id))
            func fetch(_ field: Field, from message: Descriptor) throws -> Descriptor {
                try request.read(property(field, of: message), app: app, plainText: field == .content)
            }
            guard try integer(fetch(.id, from: atPosition)) == envelope.id,
                  try integer(fetch(.id, from: selected)) == envelope.id,
                  try text(fetch(.sender, from: selected), limit: 512) == envelope.sender,
                  try text(fetch(.subject, from: selected), limit: 1024) == envelope.subject else { throw changed }
            // Use the immutable message key for the only body read, never a
            // shifting inbox position. Read-only text has no HTML or attachments.
            let content = try text(fetch(.content, from: selected), limit: 12_000)
            guard try integer(fetch(.id, from: atPosition)) == envelope.id else { throw changed }
            return content
        }
    }

    /// Exercise the descriptor codec with synthetic data only. Never send events.
    static func selfTest() throws {
        let inbox = try property(.inbox, of: .null())
        let sample = try range(2, in: inbox)
        guard sample.descriptorType == code("obj "), try integer(idDescriptor(4_500_000_000)) == 4_500_000_000 else { throw malformed }
        func pair(_ a: Descriptor, _ b: Descriptor) -> Descriptor {
            let values = Descriptor.list()
            values.insert(a, at: 1)
            values.insert(b, at: 2)
            return values
        }
        let ids = pair(.init(int32: 31), .init(int32: 64))
        let senders = pair(.init(string: "Left"), .init(string: "Right"))
        let subjects = pair(.init(string: "§1"), .init(string: "News\n\"in quotes\""))
        let rows = try parse(count: 2, ids: ids, senders: senders, subjects: subjects, verified: ids)
        guard rows.count == 2, rows[1].position == 2, rows[1].sender == "Right", rows[1].id == 64,
              rows[0].subject == "§1" else { throw malformed }
        do {
            _ = try parse(count: 2, ids: ids, senders: senders, subjects: subjects,
                          verified: pair(.init(int32: 64), .init(int32: 31)))
        } catch let failure as SkyError where failure.message == changed.message { return }
        throw malformed
    }
}
