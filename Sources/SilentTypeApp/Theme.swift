import AppKit
import SwiftUI

/// SilentType's look: deep indigo, with a violet-to-pink accent.
enum Theme {
    static let violet = Color(red: 0.545, green: 0.361, blue: 1.0)    // #8B5CFF
    static let pink = Color(red: 1.0, green: 0.435, blue: 0.710)      // #FF6FB5
    static let night = Color(red: 0.043, green: 0.063, blue: 0.125)   // #0B1020
    static let dusk = Color(red: 0.102, green: 0.078, blue: 0.251)    // #1A1440
    static let green = Color(red: 0.20, green: 0.78, blue: 0.47)
    static let amber = Color(red: 1.0, green: 0.68, blue: 0.20)

    static let accent = LinearGradient(colors: [violet, pink], startPoint: .leading, endPoint: .trailing)
    static let accentDiagonal = LinearGradient(colors: [violet, pink], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let backdrop = LinearGradient(colors: [night, dusk], startPoint: .top, endPoint: .bottom)
}

/// Upper lip with a cupid's bow over a fuller lower lip, in a unit square scaled to `rect`.
struct LipsShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * w, y: rect.minY + y * h) }
        var path = Path()
        path.move(to: p(0.0, 0.52))
        path.addCurve(to: p(0.36, 0.12), control1: p(0.14, 0.40), control2: p(0.24, 0.10))
        path.addQuadCurve(to: p(0.5, 0.26), control: p(0.45, 0.12))
        path.addQuadCurve(to: p(0.64, 0.12), control: p(0.55, 0.12))
        path.addCurve(to: p(1.0, 0.52), control1: p(0.76, 0.10), control2: p(0.86, 0.40))
        path.addCurve(to: p(0.0, 0.52), control1: p(0.80, 1.02), control2: p(0.20, 1.02))
        path.closeSubpath()
        // The line where the lips meet.
        path.move(to: p(0.06, 0.52))
        path.addQuadCurve(to: p(0.94, 0.52), control: p(0.5, 0.66))
        return path
    }
}

/// The app mark: lips on the accent gradient.
struct BrandMark: View {
    var size: CGFloat = 48

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(Theme.accentDiagonal)
            LipsShape()
                .stroke(.white, style: StrokeStyle(lineWidth: max(1.5, size * 0.07), lineJoin: .round))
                .frame(width: size * 0.62, height: size * 0.5)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A rounded panel used for every group of settings.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }
}

/// Section title above a card: a small gradient label and one line saying what the section is for.
struct SectionTitle: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .kerning(1.1)
                .foregroundStyle(Theme.accent)
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.leading, 4)
    }
}

/// One setting: what it is and what it does on the left, the control on the right.
struct OptionRow<Control: View>: View {
    let title: String
    let help: String
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(help).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            control
        }
        .padding(.vertical, 8)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1).fixedSize()
            .foregroundStyle(enabled ? Color.white : Color.secondary)
            .padding(.horizontal, 18)
            .frame(minHeight: 32)
            .background(enabled ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(0.08)), in: Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(Capsule())
    }
}

struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 14)
            .frame(minHeight: 28)
            .background(Color.primary.opacity(configuration.isPressed ? 0.14 : 0.07), in: Capsule())
            .contentShape(Capsule())
    }
}

/// A small coloured dot and label, e.g. "Ready".
struct StatusChip: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(color.opacity(0.12), in: Capsule())
    }
}

/// The menu bar icon: the app icon's mark, sound bars fading into a typing cursor.
/// While SilentType is listening the bars stand up, like a live level meter.
enum MenuBarIcon {
    static func image(active: Bool) -> NSImage {
        let heights: [CGFloat] = active ? [8, 13, 10, 12, 7] : [8, 12, 8, 4, 2]
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: true) { rect in
            NSColor.black.set()
            for (i, h) in heights.enumerated() {
                let bar = NSRect(x: 1 + CGFloat(i) * 3, y: rect.midY - h / 2, width: 2, height: h)
                NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
            }
            let cursor = NSRect(x: 16.5, y: rect.midY - 7, width: 2, height: 14)
            NSBezierPath(roundedRect: cursor, xRadius: 1, yRadius: 1).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
