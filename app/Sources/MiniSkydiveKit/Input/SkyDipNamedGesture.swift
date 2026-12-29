import Foundation

/// Only a committed explicit instruction can create one of these. Resolve
/// after switching windows and re-resolve against a fresh view after review.
public struct SkyDipNamedGesture: Equatable, Sendable {
    enum Kind: String, Sendable {
        case right = "Right-click", double = "Double-click", hover = "Hover over", drag = "Drag"
    }
    let kind: Kind
    let source: String
    let destination: String?

    static func parse(_ raw: String) throws -> Self? {
        let prefixes: [(String, Kind)] = [
            ("right click ", .right), ("right-click ", .right), ("double click ", .double),
            ("double-click ", .double), ("hover over ", .hover), ("hover ", .hover),
            ("drag from ", .drag), ("drag ", .drag)
        ]
        guard let (prefix, kind) = prefixes.first(where: { raw.lowercased().hasPrefix($0.0) }) else { return nil }
        var rest = String(raw.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        if rest.lowercased().hasPrefix("at ") { return nil }
        if rest.lowercased().hasPrefix("on ") { rest.removeFirst(3) }
        if kind == .drag, let start = rest.first, start.isNumber || ",.-+".contains(start) { return nil }
        func label(_ text: String) throws -> String {
            let lower = " " + text.lowercased() + " "
            guard SkyDipInput.safeLabel(text), !text.contains("?"), !text.contains(";"),
                  ![" and ", " then ", " if ", " unless ", " or ", " not "].contains(where: lower.contains)
            else { throw SkyDipBlock.unauthorized }
            return text
        }
        if kind == .drag {
            let parts = rest.replacingOccurrences(of: " onto ", with: " to ", options: .caseInsensitive)
                .replacingOccurrences(of: " to ", with: "\n", options: .caseInsensitive)
                .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, SkyDipCandidate.normalized(parts[0]) != SkyDipCandidate.normalized(parts[1])
            else { throw SkyDipBlock.invalid }
            return try Self(kind: kind, source: label(parts[0]), destination: label(parts[1]))
        }
        return try Self(kind: kind, source: label(rest), destination: nil)
    }

    public struct Binding: Equatable, Sendable {
        let kind: Kind
        let start: SkyDipCandidate
        let end: SkyDipCandidate?
        let target: SkyDipTarget

        var detail: String {
            func describe(_ item: SkyDipCandidate) -> String {
                let x = item.point.x - target.bounds.minX
                let y = item.point.y - target.bounds.minY
                return "“\(item.label)” (\(Int(x)), \(Int(y)))"
            }
            return "\(kind.rawValue) \(describe(start))" + (end.map { " to " + describe($0) } ?? "")
        }
    }

    public func resolve(in view: SkyDipView, originalPointer: CGPoint? = nil) throws -> SkyDipGesture {
        guard view.complete else { throw SkyDipBlock.ambiguous }
        func match(_ name: String) throws -> SkyDipCandidate {
            let item: SkyDipCandidate
            if ["here", "there", "this", "this one", "under the pointer"].contains(name.lowercased()) {
                let point = originalPointer ?? view.pointer
                let hits = view.candidates.filter { $0.bounds.contains(point) }
                guard hits.count == 1, let hit = hits.first else { throw SkyDipBlock.ambiguous }
                item = try view.unique(hit)
            } else {
                let matches = SkyDipIntent.matches(name, in: view.candidates)
                guard matches.count == 1, let only = matches.first else { throw SkyDipBlock.ambiguous }
                item = try view.unique(only)
            }
            // Links have their own destination-bound path. Gestures must
            // never turn a reviewed label into an unreviewed navigation.
            guard SkyDipInput.safeLabel(item.label), !item.bounds.isEmpty, view.target.bounds.contains(item.bounds),
                  ["AXButton", "AXDisclosureTriangle", "AXPopUpButton", "AXRow", "AXTextField", "AXTextArea",
                   "AXComboBox", "AXCheckBox", "AXRadioButton", "AXTab"].contains(item.role)
            else { throw SkyDipBlock.unauthorized }
            return item
        }
        let first = try match(source)
        let last = try destination.map(match)
        if let last, first.bounds.intersects(last.bounds) { throw SkyDipBlock.ambiguous }
        return .named(Binding(kind: kind, start: first, end: last, target: view.target))
    }
}
