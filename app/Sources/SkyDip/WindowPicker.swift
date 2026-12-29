import AppKit
import SwiftUI
import MiniSkydiveKit

struct WindowPicker: View {
    @ObservedObject var desk: Desk
    let offer: WindowOffer
    @State private var hover: Int?
    @State private var filter = ""

    private var results: [Int] {
        offer.entries.indices.filter { filter.isEmpty || offer.entries[$0].name.localizedStandardContains(filter) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(offer.closeAfterChoice == nil ? "Windows" : "Choose before closing",
                      systemImage: "macwindow.on.rectangle").font(.headline)
                Text("·  \(offer.entries.count)").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Text("Say a number or click").font(.callout).foregroundStyle(.secondary)
                CompanionTool("xmark", help: "Close window list") {
                    desk.clearWindows()
                    desk.caption = ""
                    desk.status = Desk.welcome
                }
            }
            if offer.entries.count > 6 {
                TextField("Filter by app or window title", text: $filter)
                    .textFieldStyle(.roundedBorder)
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(results, id: \.self) { index in
                        let row = offer.entries[index]
                        Button {
                            guard desk.windowOffer?.id == offer.id else { return }
                            desk.run("Window \(index + 1)")
                        } label: {
                            HStack(spacing: 10) {
                                Text("\(index + 1)").font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .monospacedDigit().foregroundStyle(MSDesign.indigoHi)
                                    .frame(width: 26, height: 24)
                                    .background(MSDesign.indigo.opacity(0.11), in: RoundedRectangle(cornerRadius: 6))
                                if row.target.pid > 0, let icon = NSRunningApplication(processIdentifier: row.target.pid)?.icon {
                                    Image(nsImage: icon).resizable().frame(width: 23, height: 23)
                                } else {
                                    Image(systemName: "macwindow").foregroundStyle(.secondary).frame(width: 23, height: 23)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: row.target.windowTitle.isEmpty ? row.app : row.target.windowTitle)
                                        .lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                                    Text(verbatim: row.app).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let initial = offer.origin, row.target.sameIdentity(as: initial) {
                                    Text("Current").font(.caption).foregroundStyle(.secondary)
                                } else if row.minimized {
                                    Image(systemName: "minus.square").foregroundStyle(.secondary)
                                } else if index == hover {
                                    Image(systemName: "arrow.up.forward").foregroundStyle(MSDesign.indigoHi)
                                }
                            }.padding(.horizontal, 8).frame(height: 43)
                                .background(.primary.opacity(hover == index ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 9))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { entered in hover = entered ? index : nil }
                    }
                    if results.isEmpty { Text("No matching windows").foregroundStyle(.secondary).padding() }
                }
            }.frame(height: min(270, max(45, CGFloat(results.count) * 45)))
        }
    }
}
