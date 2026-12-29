import ApplicationServices
import Foundation

/// A short-lived, locally reviewed field value. It has no public initializer.
/// The AX reference is only resolved and accessed on the serial input queue.
public struct SkyDipFieldSnapshot: @unchecked Sendable, Equatable, CustomStringConvertible {
    public let item: SkyDipCandidate
    public let value: String
    private let target: SkyDipTarget
    private let element: AXUIElement
    private let reviewedSelection: NSRange?

    public var description: String { "Field snapshot (private)" }

    init?(item: SkyDipCandidate, value: String, target: SkyDipTarget, element: AXUIElement, selection: NSRange? = nil) {
        guard SkyDipControls.allows(target.bundleID),
              SkyDipControls.accepts(item, in: target, roles: SkyDipControls.fields),
              value.isEmpty || SkyDipCommand.validDraft(value) else { return nil }
        self.item = item
        self.value = value
        self.target = target
        self.element = element
        self.reviewedSelection = selection
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.item == rhs.item && lhs.target == rhs.target && lhs.reviewedSelection == rhs.reviewedSelection &&
            CFEqual(lhs.element, rhs.element) && lhs.value.utf8.elementsEqual(rhs.value.utf8)
    }

    func accepts(_ text: String, in current: SkyDipTarget?) -> Bool {
        current == target && SkyDipCommand.validDraft(text) &&
            !text.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Swift string equality considers some different byte sequences
    /// equivalent. Keep even a normalization-only change made during review.
    func matches(_ field: AXUIElement, _ existing: String) -> Bool {
        guard CFEqual(element, field), value.utf8.elementsEqual(existing.utf8) else { return false }
        guard let reviewedSelection else { return true }
        return Self.selection(in: field, target: target) == reviewedSelection
    }

    static func selection(in field: AXUIElement, target: SkyDipTarget) -> NSRange? {
        var r = CFRange(location: 0, length: 0)
        guard let current = AX.focused(target), CFEqual(current, field),
              AX.read(AX.value(field, "AXSelectedTextRange"), type: .cfRange, into: &r),
              r.location >= 0, r.length >= 0 else { return nil }
        return NSRange(location: r.location, length: r.length)
    }

    static func inserting(_ text: String, into current: String, selection: NSRange) -> String? {
        guard SkyDipCommand.validDraft(text), current.isEmpty || SkyDipCommand.validDraft(current),
              selection.location >= 0, selection.location <= current.utf16.count,
              selection.length >= 0, selection.length <= current.utf16.count - selection.location else { return nil }
        // Foundation can round a zero-length range inside a surrogate pair.
        // Resolve both ends at exact extended grapheme boundaries ourselves.
        func boundary(_ offset: Int) -> String.Index? {
            if offset == current.utf16.count { return current.endIndex }
            return current.indices.first { $0.utf16Offset(in: current) == offset }
        }
        guard let start = boundary(selection.location), let end = boundary(selection.location + selection.length)
        else { return nil }
        let changed = current.replacingCharacters(in: start..<end, with: text)
        return SkyDipCommand.validDraft(changed) ? changed : nil
    }
}

extension SkyDipInput {
    /// Bind a focused editor in another app to the reviewed value and caret.
    /// A generic key sequence or a paste could instead reach a browser toolbar.
    public func prepared(_ command: SkyDipCommand, in target: SkyDipTarget,
                         generation: UInt64) async -> SkyDipCommand? {
        guard case .draft(let text) = command, !Self.allowedApp(target.bundleID, for: command) else { return command }
        guard !Task.isCancelled, generation == self.generation, target.window != nil,
              SkyDipCommand.validDraft(text), SkyDipControls.allows(target.bundleID) else { return nil }
        return await withCheckedContinuation { continuation in
            queue.async {
                guard generation == self.generation, self.observe(target.pid) == target,
                      let field = AX.focused(target), let info = SkyDipControls.metadata(field),
                      SkyDipControls.fields.contains(info.role), let label = info.label else {
                    return continuation.resume(returning: nil)
                }
                let item = SkyDipCandidate(label: label, role: info.role, bounds: info.bounds)
                guard let hit = SkyDipControls.locate(item.point, target, candidate: item), CFEqual(hit, field),
                      let selection = SkyDipFieldSnapshot.selection(in: field, target: target),
                      let value = AX.value(field, "AXValue") as? String,
                      let changed = SkyDipFieldSnapshot.inserting(text, into: value, selection: selection),
                      let snapshot = SkyDipFieldSnapshot(item: item, value: value, target: target,
                                                         element: field, selection: selection),
                      self.observe(target.pid) == target, generation == self.generation else {
                    return continuation.resume(returning: nil)
                }
                continuation.resume(returning: .replace(snapshot, changed))
            }
        }
    }

    /// Read only the approved candidate, after rechecking its metadata.
    /// No focus change, selection, clipboard access or keyboard input.
    public func fieldSnapshot(_ item: SkyDipCandidate, target: SkyDipTarget,
                              generation: UInt64) async -> SkyDipFieldSnapshot? {
        guard !Task.isCancelled, generation == self.generation,
              SkyDipControls.allows(target.bundleID),
              SkyDipControls.accepts(item, in: target, roles: SkyDipControls.fields)
        else { return nil }
        return await withCheckedContinuation { continuation in
            queue.async {
                guard generation == self.generation, self.observe(target.pid) == target,
                      let field = SkyDipControls.locate(item.point, target, candidate: item),
                      generation == self.generation, let value = AX.value(field, "AXValue") as? String,
                      self.observe(target.pid) == target, generation == self.generation
                else { return continuation.resume(returning: nil) }
                continuation.resume(returning: SkyDipFieldSnapshot(item: item, value: value,
                                                                  target: target, element: field))
            }
        }
    }
}
