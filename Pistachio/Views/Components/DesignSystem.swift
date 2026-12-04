import SwiftUI

// Design rules this app follows (Apple HIG + Liquid Glass guidance):
// - Liquid Glass lives only on the functional layer: the system tab bar, toolbars and sheets
//   get it automatically, plus a few custom controls that float over rich content
//   (the hero's quick actions). Cards, rows and backgrounds stay in the content layer.
// - One prominent (tinted) action per screen.
// - Every custom glass surface checks Reduce Transparency and falls back to an opaque fill.
// - iOS 26 APIs are gated with #available and fall back to materials / bordered styles.

enum Theme {
    /// Brand colours live in the content layer (the hero gradient) so the glass picks them up.
    /// Pistachio: deep kernel greens, with a warm shell cream and the nut's rosy skin as highlights.
    static let heroColors: [Color] = [
        Color(red: 0.16, green: 0.30, blue: 0.12), Color(red: 0.27, green: 0.45, blue: 0.17), Color(red: 0.20, green: 0.36, blue: 0.15),
        Color(red: 0.33, green: 0.52, blue: 0.20), Color(red: 0.62, green: 0.77, blue: 0.42), Color(red: 0.55, green: 0.33, blue: 0.42),
        Color(red: 0.14, green: 0.26, blue: 0.11), Color(red: 0.70, green: 0.54, blue: 0.36), Color(red: 0.22, green: 0.34, blue: 0.14),
    ]
    /// Pistachio green, for goal progress and small brand touches.
    static let pistachio = Color(red: 0.58, green: 0.77, blue: 0.45)
    static let shell = Color(red: 0.95, green: 0.91, blue: 0.82)

    static let positive = Color.green
    static let negative = Color.orange
    static let cardRadius: CGFloat = 22
}

extension ExpenseCategory {
    var color: Color { Color(hex: hex) }
}

extension Color {
    /// "#RRGGBB" → Color. Falls back to gray for malformed input.
    init(hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else {
            self = .gray
            return
        }
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }

    /// Stable colour for a payment account in charts.
    static func account(_ index: Int) -> Color {
        let palette: [Color] = [.green, .indigo, .orange, .pink, .blue, .teal, .purple, .brown]
        return palette[abs(index) % palette.count]
    }
}

// MARK: - Glass helpers

private struct GlassSurface<S: Shape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var shape: S
    var interactive: Bool
    var tint: Color?

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(.secondarySystemBackground), in: shape)
        } else if #available(iOS 26, *) {
            content.glassEffect(glass, in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }

    @available(iOS 26, *)
    private var glass: Glass {
        var g = Glass.regular
        if let tint { g = g.tint(tint) }
        return interactive ? g.interactive() : g
    }
}

extension View {
    /// Liquid Glass on iOS 26+, a material on older systems, opaque with Reduce Transparency.
    /// Apply after layout and appearance modifiers, and only to floating controls.
    func glassSurface(in shape: some Shape = Capsule(), interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(GlassSurface(shape: shape, interactive: interactive, tint: tint))
    }

    /// `.glass` / `.glassProminent` on iOS 26+, bordered styles before.
    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        if #available(iOS 26, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }

    /// Groups nearby glass controls so they sample the same backdrop and can morph together.
    @ViewBuilder
    func glassGroup(spacing: CGFloat) -> some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: spacing) { self }
        } else {
            self
        }
    }

    /// Content-layer card: a plain grouped surface, never glass.
    func card(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: Theme.cardRadius))
    }

    /// Tab bar shrinks while scrolling on iOS 26.
    @ViewBuilder
    func minimizingTabBar() -> some View {
        if #available(iOS 26, *) {
            tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
    }
}

// MARK: - Hero background

/// Slowly shifting brand gradient used behind the dashboard hero. Respects Reduce Motion.
struct HeroBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15, paused: reduceMotion)) { context in
            let phase = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 20) / 20 * 2 * Double.pi
            let center = SIMD2<Float>(Float(0.5 + 0.12 * sin(phase)), Float(0.5 + 0.1 * cos(phase)))
            let points: [SIMD2<Float>] = [
                SIMD2(0, 0), SIMD2(0.5, 0), SIMD2(1, 0),
                SIMD2(0, 0.5), center, SIMD2(1, 0.5),
                SIMD2(0, 1), SIMD2(0.5, 1), SIMD2(1, 1),
            ]
            MeshGradient(width: 3, height: 3, points: points, colors: Theme.heroColors)
        }
    }
}

// MARK: - Amount text

/// Large rounded amount that rolls digits when it changes.
struct AmountText: View {
    var amount: Decimal
    var currency: String
    var font: Font = .system(size: 40, weight: .bold, design: .rounded)

    var body: some View {
        Text(Money.format(amount, currency))
            .font(font)
            .monospacedDigit()
            .contentTransition(.numericText(value: amount.doubleValue))
            .animation(.snappy, value: amount)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}

// MARK: - Category icon

struct CategoryIcon: View {
    var category: ExpenseCategory
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: category.symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(category.color)
            .frame(width: size, height: size)
            .background(category.color.opacity(0.15), in: .rect(cornerRadius: size * 0.3))
            .accessibilityHidden(true)
    }
}

// MARK: - Section header

struct SectionTitle: View {
    var title: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold))
            Spacer()
            if let trailing {
                Text(trailing).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }
}
