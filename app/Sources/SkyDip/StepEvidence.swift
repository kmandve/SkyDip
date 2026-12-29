import Foundation
import MiniSkydiveKit

/// A button can disappear on navigation without ever changing its AX state.
/// Derive a specific witness from the committed request before pressing it.
/// Never use a title, focus, unrelated text, a model guess or a vanished node.
enum StepEvidence: Equatable {
    case control(String, field: Bool)
    case labeledValue(String)

    var label: String {
        switch self {
        case .control(let label, _), .labeledValue(let label): return label
        }
    }

    static func result(for goal: String) -> Self? {
        GoalEvidence.requestedLabel(goal).map { .labeledValue($0) }
    }

    static func expected(_ job: SkyDipProgress) -> Self? {
        let next = job.steps.dropFirst(job.index + 1).first
        guard next?.expectation == nil else { return nil }
        switch job.current {
        case .press, .link, .email:
            switch next {
            case .fill(let name, _), .replace(let name, _): return .control(name, field: true)
            case .press(let name): return .control(name, field: false)
            case .consult(let request):
                return SkyDipNavigation.parse(request).map { .labeledValue($0.field) }
            default: return nil
            }
        case .goal(let goal) where job.adjustments.isEmpty: return result(for: goal)
        default: return nil
        }
    }

    func isAbsent(in view: SkyDipView) -> Bool {
        guard view.complete, SkyDipInput.safeLabel(label) else { return false }
        switch self {
        case .control: return SkyDipIntent.matches(label, in: view.candidates).isEmpty
        case .labeledValue:
            // Also reject ambiguous, partial or previously visible rows.
            let needle = label.lowercased().split { !$0.isLetter && !$0.isNumber }
            return !needle.isEmpty && !view.visibleText.contains {
                $0.lowercased().split { !$0.isLetter && !$0.isNumber }.starts(with: needle)
            }
        }
    }

    func isSatisfied(by view: SkyDipView) -> Bool {
        guard view.complete else { return false }
        switch self {
        case .control(let name, let field):
            let matches = SkyDipIntent.matches(name, in: view.candidates)
            guard matches.count == 1, let item = matches.first,
                  SkyDipInput.safeLabel(item.label), view.target.bounds.contains(item.bounds),
                  !item.bounds.isEmpty, (try? view.unique(item)) == item else { return false }
            if field { return ["AXTextField", "AXTextArea", "AXComboBox"].contains(item.role) }
            return ["AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXTab",
                    "AXDisclosureTriangle", "AXPopUpButton"].contains(item.role)
        case .labeledValue(let name): return GoalEvidence.value(for: name, lines: view.visibleText) != nil
        }
    }
}
