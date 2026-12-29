import Foundation

/// A page change provides no proof of selection. Capture the identities that
/// belong to one strip, and require exactly the requested structural change.
struct SkyDipTabWitness<Key: Hashable> {
    enum Operation { case select(Int), open, close }
    let ordered: [Key]
    let selected: Int

    init?(_ ordered: [Key], selected: Int) {
        guard ordered.indices.contains(selected), Set(ordered).count == ordered.count else { return nil }
        self.ordered = ordered
        self.selected = selected
    }

    func proves(_ operation: Operation, after: Self?) -> Bool {
        guard let after else { return false }
        switch operation {
        case .select(let expected):
            return after.selected == expected && ordered == after.ordered
        case .open:
            guard after.ordered.count == ordered.count + 1 else { return false }
            var survivors = after.ordered
            let selected = survivors.remove(at: after.selected)
            return !ordered.contains(selected) && survivors == ordered
        case .close:
            var survivors = ordered
            survivors.remove(at: selected)
            return after.ordered == survivors
        }
    }
}

struct SkyDipScrollSignal {
    private let down: Bool
    private let original: Double
    private let range: ClosedRange<Double>
    init?(direction: Int, value: Double, minimum: Double, maximum: Double) {
        guard minimum.isFinite, maximum.isFinite, minimum < maximum, value.isFinite,
              value >= minimum && value <= maximum, direction != 0,
              direction > 0 ? value < maximum : value > minimum else { return nil }
        down = direction > 0
        original = value
        range = minimum...maximum
    }

    func advanced(to value: Double) -> Bool {
        range.contains(value) && (down ? value > original : value < original)
    }
}
