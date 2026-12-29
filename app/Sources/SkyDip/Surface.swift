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

/// Mark changed words on each side, keeping all spaces, punctuation and
/// capitalization in the original string. The text sent to the editor is
/// always the unmodified recognizer result.
enum TranscriptDifference {
    static func emphasis(in text: String, against other: String?) -> [Range<String.Index>] {
        guard let other, !other.isEmpty, other != text,
              text.utf8.count <= 1600, other.utf8.count <= 1600 else { return [] }
        let words = text.split(whereSeparator: \.isWhitespace)
        let baseline = other.split(whereSeparator: \.isWhitespace)
        guard words.count <= 96, baseline.count <= 96 else { return [] }
        return words.difference(from: baseline).compactMap { change in
            if case let .insert(i, _, _) = change { return words[i].startIndex..<words[i].endIndex }
            return nil
        }
    }
}

struct TranscriptRow: View {
    let engine: String
    let text: String?
    var selectable = false
    var comparedTo: String?

    private func highlighted(_ value: String) -> AttributedString {
        var shown = AttributedString(value)
        for part in TranscriptDifference.emphasis(in: value, against: comparedTo) {
            if let range = Range(part, in: shown) {
                shown[range].foregroundColor = SkyColor.blue
                shown[range].inlinePresentationIntent = .stronglyEmphasized
            }
        }
        return shown
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(engine).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            if let text, !text.isEmpty {
                Text(highlighted(text)).font(.system(size: 14, weight: .medium))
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

/// The level is driven by incoming audio. No display link runs at rest.
struct VoiceDisc: View {
    let listening: Bool
    let starting: Bool
    let paused: Bool
    let level: Float
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hovering = false

    var body: some View {
        let live = listening && !starting
        ZStack {
            Circle().fill((live ? SkyColor.green : SkyColor.blue).opacity(hovering || live ? 0.15 : 0.085))
            if live {
                HStack(spacing: 2.2) {
                    ForEach(0..<5, id: \.self) { i in
                        Capsule().frame(width: 2.25, height: height(i))
                    }
                }.foregroundStyle(SkyColor.green)
                    .animation(still ? nil : .easeOut(duration: 0.11), value: level)
                    .transition(.opacity)
            } else {
                Image(systemName: paused ? "pause.fill" : starting ? "ellipsis" : "mic.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(SkyColor.blue)
                    .transition(.opacity)
            }
        }.frame(width: 36, height: 36)
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .scaleEffect(still ? 1 : (hovering ? 1.045 : 1))
            .animation(still ? nil : .spring(response: 0.26, dampingFraction: 0.87), value: hovering)
            .animation(still ? nil : .easeInOut(duration: 0.22), value: live)
    }

    private func height(_ index: Int) -> CGFloat {
        let rest: [CGFloat] = [4, 9, 14, 8, 4]
        let peak: [CGFloat] = [12, 21, 17, 20, 11]
        let energy = min(1, sqrt(CGFloat(max(0, level))) * 1.65)
        return still ? rest[index] : rest[index] + (peak[index] - rest[index]) * energy
    }
}

struct CompanionSurface: ViewModifier {
    let active: Bool
    let reviewing: Bool
    let focused: Bool
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 29, style: .continuous)
        let accent = reviewing ? SkyColor.warning : active ? SkyColor.green : SkyColor.blue
        let bright = focused || active || reviewing
        let high = contrast == .increased
        let ink = Color.primary.opacity(high ? 0.57 : (scheme == .dark ? 0.15 : 0.12))
        return content
            .background {
                ZStack {
                    if !solid && !high { shape.fill(.ultraThickMaterial) }
                    shape.fill(SkyColor.surface.opacity(solid || high ? 1 : 0.8))
                    shape.fill(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.035 : 0.38), .clear],
                                              startPoint: .top, endPoint: .bottom))
                    shape.strokeBorder(bright ? accent.opacity(high ? 1 : 0.48) : ink,
                                       lineWidth: high ? 1.4 : bright ? 1.1 : 0.65)
                        .animation(still ? nil : .easeOut(duration: 0.21), value: bright)
                }
                .shadow(color: .black.opacity(scheme == .dark ? 0.15 : 0.075), radius: 7, y: 3)
            }
    }
}
