import AppKit
import SwiftUI
import MiniSkydiveKit

/// The user can correct dictated text in place without reparsing it. The
/// underlying snapshot, selection, process and window remain immutable.
struct WritingReview {
    let title: String
    let verb: String
    let destination: String
    let current: String?
    var value: String

    init?(_ command: SkyDipCommand, in target: SkyDipTarget) {
        let field: String
        switch command {
        case .replace(let original, let text):
            current = original.value
            field = original.item.label
            value = text
            verb = original.value.isEmpty ? "Insert" : "Replace"
        case .fill(let item, let text):
            current = nil
            field = item.label
            value = text
            verb = "Fill"
        case .draft(let text):
            current = nil
            field = "at the cursor"
            value = text
            verb = "Insert"
        default: return nil
        }
        let app = NSRunningApplication(processIdentifier: target.pid)
        let name = app?.bundleIdentifier == target.bundleID ? app?.localizedName : nil
        destination = [name ?? target.bundleID, target.windowTitle].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        title = current?.isEmpty == false ? "Replace text in \(field)" :
            field == "at the cursor" ? "Insert at the cursor" : "Write in \(field)"
    }

    static func accepts(_ value: String) -> Bool {
        SkyDipCommand.validDraft(value) && !value.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var valid: Bool { Self.accepts(value) }
}

extension SkyDipCommand {
    func edited(to value: String) throws -> Self {
        guard WritingReview.accepts(value) else { throw SkyDipBlock.invalid }
        switch self {
        case .draft: return .draft(value)
        case .fill(let item, _): return .fill(item, value)
        case .replace(let snapshot, _): return .replace(snapshot, value)
        default: throw SkyDipBlock.unauthorized
        }
    }
}

struct WritingEditor: View {
    @ObservedObject var desk: Desk
    let id: UUID
    let writing: WritingReview
    var body: some View {
        Text(verbatim: writing.destination)
            .font(.callout).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
        if let old = writing.current, !old.isEmpty {
            Text("Current text").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                Text(verbatim: old).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 70).fixedSize(horizontal: false, vertical: true)
        }
        TextField("Text to insert", text: Binding(
            get: { desk.review?.id == id ? desk.review?.writing?.value ?? "" : "" },
            set: { desk.revise($0, id: id) }
        ), axis: .vertical)
        .font(.body).textFieldStyle(.plain).lineLimit(1...6)
        .padding(10)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.15)))
        .accessibilityLabel("Edit the proposed text")
        if writing.valid {
            Text("Edit before applying. SkyDip won’t press Return.")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Text("Use one nonempty line of up to 2,048 characters.")
                .font(.callout).foregroundStyle(.orange)
        }
    }
}
