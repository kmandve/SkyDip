import ApplicationServices
import Foundation

/// A short-lived, locally reviewed field value. It has no public initializer.
/// The AX reference is only resolved and accessed on the serial input queue.
public struct SkyDipFieldSnapshot: @unchecked Sendable, Equatable, CustomStringConvertible {
    public let item: SkyDipCandidate
    public let value: String
    private let target: SkyDipTarget
    private let element: AXUIElement

    public var description: String { "Field snapshot (private)" }

    init?(item: SkyDipCandidate, value: String, target: SkyDipTarget, element: AXUIElement) {
        guard SkyDipControls.allows(target.bundleID),
              SkyDipControls.accepts(item, in: target, roles: SkyDipControls.fields),
              value.isEmpty || SkyDipCommand.validDraft(value) else { return nil }
        self.item = item
        self.value = value
        self.target = target
        self.element = element
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.item == rhs.item && lhs.target == rhs.target && lhs.matches(rhs.element, rhs.value)
    }

    func accepts(_ text: String, in current: SkyDipTarget?) -> Bool {
        current == target && SkyDipCommand.validDraft(text) &&
            !text.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Swift string equality considers some different byte sequences
    /// equivalent. Keep even a normalization-only change made during review.
    func matches(_ field: AXUIElement, _ existing: String) -> Bool {
        CFEqual(element, field) && value.utf8.elementsEqual(existing.utf8)
    }
}

extension SkyDipInput {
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
