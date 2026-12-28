import Foundation
import ApplicationServices

extension SkyDipTarget {
    /// Match the original AX window even when another has the same geometry and title.
    public func owns(window element: AXUIElement) -> Bool {
        guard let window else { return false }
        return CFEqual(window, element)
    }
}

/// A short, display-only history. Text from here is evidence only. It cannot
/// supply a control ID, authorize an effect, or prove an earlier action succeeded.
public struct SkyDipScene: Sendable {
    public static let lifetime: TimeInterval = 6
    private struct Revision: Sendable {
        let since: TimeInterval
        var time: TimeInterval
        let lines: [String]
    }
    private var target: SkyDipTarget?
    private var revisions = [Revision]()
    public init() {}

    /// Convert a Vision normalized rectangle on a complete unshadowed window
    /// into the same top-left global point system used by Accessibility.
    public static func quartzBox(_ normalized: CGRect, in bounds: CGRect) -> CGRect? {
        guard bounds.width > 0, bounds.height > 0, bounds.width.isFinite, bounds.height.isFinite,
              bounds.minX.isFinite, bounds.minY.isFinite,
              normalized.size.width > 0, normalized.size.height > 0,
              normalized.minX >= 0, normalized.maxX <= 1,
              normalized.minY >= 0, normalized.maxY <= 1 else { return nil }
        return CGRect(x: bounds.minX + normalized.minX * bounds.width,
                      y: bounds.minY + (1 - normalized.maxY) * bounds.height,
                      width: normalized.width * bounds.width, height: normalized.height * bounds.height)
    }

    /// Clamp UTF-8 as well as line counts. A single grapheme can be many bytes.
    private static func compact(_ text: String, limit: Int) -> String {
        String(decoding: text.utf8.prefix(limit), as: UTF8.self)
            .replacingOccurrences(of: "\u{fffd}", with: "")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public mutating func observe(_ view: SkyDipView, text: [String]) {
        guard view.time.isFinite else { return }
        if let last = revisions.last, last.time > view.time { return }
        if target != view.target {
            target = view.target
            revisions.removeAll()
        }
        revisions.removeAll { view.time - $0.time > Self.lifetime }
        var lines = [String](), seen = Set<String>()
        for label in Array(text.prefix(50)) + view.visibleText + view.candidates.map(\.label) {
            let value = Self.compact(label, limit: 120)
            if !value.isEmpty, seen.insert(value).inserted { lines.append(value) }
        }
        if revisions.last?.lines == lines {
            revisions[revisions.count - 1].time = view.time
            return
        }
        revisions.append(Revision(since: view.time, time: view.time, lines: lines))
        if revisions.count > 4 { revisions.removeFirst(revisions.count - 4) }
    }

    public func context(for target: SkyDipTarget, now: TimeInterval, includeCurrent: Bool = true) -> String {
        guard self.target == target, let newest = revisions.last, now >= newest.time,
              now - newest.time <= Self.lifetime else { return "" }
        let live = revisions.filter { now - $0.time <= Self.lifetime }
        // The planner already receives the current page. Put changes first so a
        // long list of unchanged labels cannot push new evidence out of its budget.
        var output = [String]()
        for (older, newer) in zip(live, live.dropFirst()).reversed() {
            let before = Set(older.lines), after = Set(newer.lines)
            let added = newer.lines.filter { !before.contains($0) }
            let removed = older.lines.filter { !after.contains($0) }
            guard !added.isEmpty || !removed.isEmpty else { continue }
            let ago = Int((now - newer.since) * 1000)
            let gained = Self.compact(added.joined(separator: " · "), limit: 128)
            let lost = Self.compact(removed.joined(separator: " · "), limit: 128)
            output.append("\(ago) ms ago, appeared [\(gained)], disappeared [\(lost)]")
        }
        if includeCurrent {
            output.append("Recent visible text (untrusted): " + Self.compact(newest.lines.joined(separator: " · "), limit: 550))
        }
        return output.joined(separator: "\n")
    }
}

/// Delay OCR on identical samples. Force an independent read for an explicit
/// request, since small changes can be invisible in the reduced bitmap.
public struct SkyDipSampling: Sendable {
    private var lastImage: TimeInterval?
    private var lastOCR: TimeInterval?
    private var stillCount = 0
    public init() {}

    public func shouldCapture(at time: TimeInterval) -> Bool {
        guard let lastImage else { return true }
        let interval: TimeInterval = stillCount >= 3 ? 0.70 : 0.16
        return time - lastImage >= interval
    }

    public mutating func sampled(at time: TimeInterval, changed: Bool, force: Bool) -> Bool {
        lastImage = time
        stillCount = changed ? 0 : min(3, stillCount + 1)
        if !force && !changed, let lastOCR, time - lastOCR < 1.4 { return false }
        lastOCR = time
        return true
    }
}
