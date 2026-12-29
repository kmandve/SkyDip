import AppKit
import SwiftUI

// Extracted from MiniSkydive's FloatingCompanionView. Shared by both macOS
// targets so the idle bar, microphone, indicators and hit areas stay aligned.
package enum MSDesign {
    package static func adaptive(_ lightHex: UInt32, _ darkHex: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { app in
            let isDark = app.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            return isDark ? NSColor(hex: darkHex, alpha: darkAlpha) : NSColor(hex: lightHex, alpha: lightAlpha)
        })
    }

    package static let indigo = adaptive(0x4F46E5, 0x6366F1)
    package static let indigoHi = adaptive(0x6366F1, 0x818CF8)
    package static let sky = adaptive(0x06B6D4, 0x22D3EE)
    package static let emerald = adaptive(0x059669, 0x10B981)
    package static let amber = adaptive(0xD97706, 0xF59E0B)
    package static let rose = adaptive(0xE11D48, 0xFB7185)
    package static let purple = adaptive(0x7C3AED, 0xA855F7)
}

package struct CompanionVoicePill: View {
    let active: Bool
    let speaking: Bool
    let label: String
    let level: Double
    let color: Color

    package init(active: Bool, speaking: Bool, label: String, level: Double, color: Color) {
        self.active = active
        self.speaking = speaking
        self.label = label
        self.level = level
        self.color = color
    }

    package var body: some View {
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(active ? color.opacity(0.17) : Color.clear)
                    .frame(width: 24, height: 24)
                if active {
                    BarWaveform(speaking: speaking, level: level, color: color)
                } else {
                    Image(systemName: "mic.slash.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(active ? color : Color.primary.opacity(0.78))
                .lineLimit(1)
                .frame(maxWidth: 116, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.trailing, 4)
        }
        .padding(.leading, 5)
        .padding(.trailing, 6)
        .frame(height: 32)
        .background(Capsule().fill(active ? color.opacity(0.13) : Color.primary.opacity(0.055)))
        .overlay(Capsule().strokeBorder(active ? color.opacity(0.5) : Color.primary.opacity(0.13), lineWidth: 0.75))
        .clipShape(Capsule())
    }
}

package struct CompanionTool: View {
    @State private var over = false
    let icon: String
    let active: Bool
    let help: String
    let action: () -> Void

    package init(_ icon: String, active: Bool = false, help: String, action: @escaping () -> Void) {
        self.icon = icon
        self.active = active
        self.help = help
        self.action = action
    }

    package var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? MSDesign.indigoHi : (over ? Color.primary : Color.secondary))
                .frame(width: 28, height: 28)
                .background(Circle().fill(active ? MSDesign.indigo.opacity(0.14) : Color.primary.opacity(over ? 0.08 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct CompanionCapsule: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let barWidth: CGFloat
    let highlighted: Bool

    func body(content: Content) -> some View {
        content
        .padding(.horizontal, 9)
        .frame(width: barWidth, height: 52)
        .background(
            Capsule()
                .fill(reduceTransparency ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.regularMaterial))
                .shadow(color: Color.black.opacity(0.18), radius: 7, y: 3)
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            highlighted ? MSDesign.indigoHi : Color.primary.opacity(0.23),
                            highlighted ? MSDesign.sky : Color.primary.opacity(0.12),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: highlighted ? 1.3 : 0.8
                )
        )
    }
}

package extension View {
    func companionCapsule(width: CGFloat, highlighted: Bool) -> some View {
        modifier(CompanionCapsule(barWidth: width, highlighted: highlighted))
    }
}

/// Compact 4-bar animated sine-wave + mic-boosted waveform inside the MiniSkydive Floating Bar.
private struct BarWaveform: View {
    let speaking: Bool
    let level: Double
    let color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.08, paused: reduceMotion || !speaking)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.2) {
                ForEach(0..<4, id: \.self) { i in
                    let w: [Double] = [0.55, 1.0, 0.82, 0.50]
                    let wave = 0.28 + 0.24 * abs(sin(t * (speaking ? 10.0 : 3.2) + Double(i) * 1.1))
                    let boost = min(1.0, level * 1.7 + (speaking ? 0.42 : 0.0))
                    let h = max(4, min(16, (wave + boost * 0.72) * w[i] * 16))
                    Capsule().fill(color).frame(width: 2.4, height: h)
                }
            }
        }
    }
}
