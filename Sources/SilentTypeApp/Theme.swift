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

    var body: some View { AppIconView(size: size) }
}

/// Spacing on a 4 pt grid. Use these instead of hand-typed numbers.
enum Space {
    static let xxs: CGFloat = 2    // a title to its description
    static let xs: CGFloat = 4
    static let s: CGFloat = 8      // a section heading to its card
    static let m: CGFloat = 12
    static let l: CGFloat = 16     // row inset inside a card
    static let xl: CGFloat = 24    // between sections
    static let xxl: CGFloat = 32   // page edge
}

/// The type scale. Every screen uses these six styles.
enum Typo {
    static let pageTitle = Font.system(size: 22, weight: .bold)
    static let sectionTitle = Font.system(size: 13, weight: .semibold)
    static let rowTitle = Font.system(size: 13, weight: .medium)
    static let body = Font.system(size: 13)
    static let help = Font.system(size: 12)
    static let caption = Font.system(size: 11)
    /// Text to read aloud from a normal distance (reading practice only).
    static let reading = Font.system(size: 24, weight: .medium)
}

extension Theme {
    /// Card surface: white on the light window, a lifted grey on the dark one.
    static let cardFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.055)
            : NSColor(white: 1, alpha: 0.92)
    })
    static let cardStroke = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.08)
            : NSColor(white: 0, alpha: 0.07)
    })
}

/// The title at the top of a page, with an optional line under it and actions on the right.
struct PageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title).font(Typo.pageTitle)
                if let subtitle {
                    Text(subtitle).font(Typo.body).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Space.m)
            trailing
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Text tabs under a page title, e.g. General · Shortcuts · Audio. Quieter than a segmented control.
struct PageTabs<Value: Hashable>: View {
    let items: [(String, Value)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: Space.xs) {
            ForEach(items, id: \.1) { item in
                let on = item.1 == selection
                Button { selection = item.1 } label: {
                    Text(item.0)
                        .font(.system(size: 13, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .padding(.horizontal, Space.m)
                        .frame(height: 28)
                        .background(on ? Color.primary.opacity(0.08) : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// A rounded panel. `rows: true` is for a stack of OptionRows split by Dividers: the rows bring
/// their own vertical padding, so the card adds only a little.
struct Card<Content: View>: View {
    var padding: CGFloat = Space.l
    var rows: Bool = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, padding)
            .padding(.vertical, rows ? Space.xs : padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.cardFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.cardStroke))
    }
}

/// Section heading above a card: a plain title and one quiet line saying what the section is for.
struct SectionTitle: View {
    let title: String
    var detail: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(title).font(Typo.sectionTitle)
            if !detail.isEmpty {
                Text(detail).font(Typo.help).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Space.xs)
    }
}

/// One setting: what it is and what it does on the left, the control on the right.
struct OptionRow<Control: View>: View {
    let title: String
    let help: String
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title).font(Typo.rowTitle)
                if !help.isEmpty {
                    Text(help).font(Typo.help).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control.controlSize(.small)
        }
        .padding(.vertical, Space.m)
        .frame(minHeight: 44)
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

/// Hides the window title in the toolbar (each page draws its own). macOS 15 and later.
struct HideWindowTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.toolbar(removing: .title)
        } else {
            content
        }
    }
}
