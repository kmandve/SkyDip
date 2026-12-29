import SwiftUI

/// The same folded wing as the bundle icon, without the icon's optical insets.
struct SkyDipMark: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 110, y: size.height / 110)
            let base = Path(roundedRect: CGRect(x: 0, y: 0, width: 110, height: 110), cornerRadius: 26, style: .continuous)
            let gradient = Gradient(colors: [Color(.sRGB, red: 0.14, green: 0.79, blue: 0.98),
                                             Color(.sRGB, red: 0.07, green: 0.18, blue: 0.71)])
            ctx.fill(base, with: .linearGradient(gradient, startPoint: CGPoint(x: 70, y: 0), endPoint: CGPoint(x: 40, y: 110)))
            var wing = Path()
            wing.move(to: CGPoint(x: 16, y: 33))
            wing.addCurve(to: CGPoint(x: 94, y: 33), control1: CGPoint(x: 28, y: 18), control2: CGPoint(x: 82, y: 18))
            wing.addLine(to: CGPoint(x: 55, y: 85))
            wing.addLine(to: CGPoint(x: 52, y: 45))
            wing.closeSubpath()
            ctx.fill(wing, with: .color(.white))
            var fold = Path()
            fold.move(to: CGPoint(x: 26, y: 52))
            fold.addLine(to: CGPoint(x: 45, y: 58))
            fold.addLine(to: CGPoint(x: 48, y: 81))
            fold.closeSubpath()
            ctx.fill(fold, with: .color(.white.opacity(0.72)))
        }.accessibilityHidden(true)
    }
}
