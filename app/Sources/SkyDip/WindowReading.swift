import AppKit
import MiniSkydiveKit
import SwiftUI

/// A user-selected set of live windows. Excerpts stay in this one request
/// and are never interpreted as steps. No idle capture of background apps.
struct ReadingSelection {
    let choices: [SkyDipWindow]
    private(set) var picked: Set<Int>
    var valid: Bool { (2...5).contains(picked.count) }
    var selected: [SkyDipWindow] { choices.indices.filter(picked.contains).map { choices[$0] } }

    static func requested(_ text: String) -> Bool {
        let value = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let words = value.split { !$0.isLetter && $0 != "'" }
        guard text.utf8.count <= 2048, words.contains("windows"), !text.contains("\n"),
              !text.contains(";"), !text.hasPrefix("\""), !text.hasPrefix("“"),
              !["how do ", "how can ", "how to ", "what if "].contains(where: value.hasPrefix),
              !words.contains(where: { ["then", "delete", "cancel", "clear", "don't", "not", "never",
                  "send", "close", "pay", "buy", "submit", "install", "type", "click", "press", "enter",
                  "password", "tokens", "token", "secret", "execute", "terminal"].contains($0) }) else { return false }
        return ["compare ", "contrast ", "summarize ", "summarise ", "read ", "extract ", "review ",
                "what ", "which ", "where ", "tell me ", "calculate ", "synthesize ", "explain "]
            .contains(where: value.hasPrefix)
    }

    init(goal: String, choices: [SkyDipWindow]) throws {
        guard choices.count >= 2 else { throw SkyDipBlock.ambiguous }
        self.choices = choices
        let counts: [Substring:Int] = ["both":2, "two":2, "three":3, "four":4, "five":5, "2":2, "3":3, "4":4, "5":5]
        let words = goal.lowercased().split { !$0.isNumber && !$0.isLetter }
        let count = words.compactMap { counts[$0] }.first
        let named = choices.indices.filter { DesktopContext.named(choices[$0], in: goal) }
        if named.count >= 2 { picked = Set(named.prefix(count ?? 5)) }
        else if named.count == 1 {
            var order = named
            for i in choices.indices where !order.contains(i) { order.append(i) }
            picked = Set(order.prefix(count ?? 2))
        } else { picked = Set(choices.indices.prefix(count ?? (words.contains("all") ? 5 : 2))) }
    }

    mutating func toggle(_ index: Int) {
        guard choices.indices.contains(index) else { return }
        if picked.remove(index) == nil && picked.count < 5 { picked.insert(index) }
    }
}

struct ReadingPicker: View {
    @ObservedObject var desk: Desk
    let id: UUID
    let selection: ReadingSelection
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(selection.choices.indices, id: \.self) { index in
                        let row = selection.choices[index]
                        Toggle(isOn: Binding(get: { selection.picked.contains(index) }, set: { on in
                            guard let request = desk.review, request.id == id,
                                  request.reading?.picked.contains(index) != on else { return }
                            desk.review?.reading?.toggle(index)
                        })) {
                            Text(verbatim: row.name).lineLimit(1).truncationMode(.middle)
                        }
                        .toggleStyle(.checkbox)
                        .disabled(selection.picked.count == 5 && !selection.picked.contains(index))
                        .padding(.vertical, 2)
                    }
                }.padding(.horizontal, 2)
            }.frame(height: min(170, CGFloat(selection.choices.count) * 28))
            Text("\(selection.picked.count) selected · Choose 2 to 5").font(.caption).foregroundStyle(.secondary)
        }
    }
}

extension Desk {
    func compareWindows(_ goal: String, scope: UUID, generation: UInt64, pid: pid_t?) async throws -> String {
        guard drive, testSurface != nil || requireAccess(), let start = await input.target(), start.pid == pid,
              !SkyVision.isExcluded(start.bundleID, exclusions: exclusions) else { throw SkyDipBlock.changed }
        let rows = await availableWindows(generation: generation).filter { !$0.minimized }
        try guardCurrent(scope)
        guard let source = rows.first(where: { $0.target == start }), rows.count >= 2 else {
            throw SkyError("Open at least two accessible windows and try again.")
        }
        let set = try ReadingSelection(goal: goal, choices: [source] + rows.filter { !$0.target.sameIdentity(as: start) })
        let pick = Review(title: "Which windows should I read?", details: goal, accept: "Read windows",
                          note: "I’ll visit the selected windows, read visible text, then return here. You’ll review any cloud request separately.",
                          reading: set)
        guard let chosen = await reviewed(pick)?.reading, chosen.valid else { throw CancellationError() }
        let selected = chosen.selected
        var sources = SkyDipSources()
        var current = start
        func visit(_ row: SkyDipWindow) async throws {
            try guardCurrent(scope)
            guard drive, input.generation == generation, await input.target() == current,
                  !SkyVision.isExcluded(row.target.bundleID, exclusions: exclusions) else { throw SkyDipBlock.changed }
            if current == row.target { return }
            _ = try await raise(row, from: current, scope: scope, generation: generation, pid: current.pid)
            current = row.target
            guard await input.target() == current else { throw SkyDipBlock.changed }
            try guardCurrent(scope)
            stepsDone.append("Switched to \(row.app)")
        }
        do {
            for (i, row) in selected.enumerated() {
                status = "Reading \(row.app) · \(i+1) of \(selected.count)"
                try await visit(row)
                let lines = try await readPage(row.target, scope: scope)
                let useful = GoalEvidence.prioritized(lines, for: goal, bytes: 1350)
                let title = SkyVision.containsURL(row.name) ? row.app : row.name
                try sources.add(name: title, content: useful.joined(separator: "\n"))
            }
        } catch {
            // Restore only when still in our own unchanged window.
            if current != start, !Task.isCancelled { try? await visit(source) }
            throw error
        }
        try await visit(source)
        try guardCurrent(scope)
        taskSharing = nil
        let compare = route == .local && GoalEvidence.comparison(goal)
        let prompt = try Self.sourcePrompt(goal, sources: sources, comparison: compare)
        status = "Reading the excerpts…"
        let response: String
        if route == .local, testSurface == nil {
            response = try await SkyVision.local(prompt: prompt, frame: nil, comparison: compare)
            responseRoute = .local
        } else {
            response = try await reasonWithModel(prompt, goal: goal, target: start, scope: scope, frame: nil,
                                                actions: [.answer, .clarify])
        }
        try guardCurrent(scope)
        try showReadOnly(response, comparison: compare)
        return "Read visible excerpts from \(selected.count) windows."
    }
}
