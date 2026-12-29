import MiniSkydiveKit
import SwiftUI

/// Small controls share the same continuous silhouette on macOS 13 and newer.
enum SkyColor {
    static let blue = MSDesign.adaptive(0x165AD9, 0x77AEFF)
    static let solidBlue = MSDesign.adaptive(0x155BD6, 0x2461D4)
    static let green = MSDesign.adaptive(0x05705A, 0x59D9AD)
    static let surface = MSDesign.adaptive(0xFAFBFD, 0x24252A)
    static let inset = MSDesign.adaptive(0x101D33, 0xEDF4FF, lightAlpha: 0.06, darkAlpha: 0.085)
    static let warning = MSDesign.adaptive(0x985012, 0xFFBD72)
}

struct SkyButton: ButtonStyle {
    var fill: Color? = nil
    var inset: CGFloat = 13
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(fill == nil ? Color.primary : .white)
            .padding(.horizontal, inset)
            .frame(minHeight: 30)
            .background(fill ?? SkyColor.inset, in: Capsule())
            .contentShape(Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.76 : 1) : 0.44)
            .scaleEffect(configuration.isPressed && !still ? 0.96 : 1)
            .animation(still ? nil : .spring(response: 0.22, dampingFraction: 0.81), value: configuration.isPressed)
    }
}

struct TranscriptRow: View {
    let engine: String
    let text: String?
    var selectable = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(engine).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            if let text, !text.isEmpty {
                Text(verbatim: text).font(.system(size: 14, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if selectable {
                    Image(systemName: "arrow.up.left").foregroundStyle(SkyColor.blue).font(.callout)
                }
            } else {
                Text("No transcript").foregroundStyle(.secondary).font(.callout)
                Spacer()
            }
        }.frame(minHeight: 25).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}
