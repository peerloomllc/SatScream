import SwiftUI

// Maps directly to Android res/values/colors.xml and res/values-night/colors.xml
extension Color {
    // Use these via environment's colorScheme, or let SwiftUI's dark mode handle it
    // by defining light/dark pairs.

    static let backgroundMain = Color("backgroundMain")
    static let dividerLine    = Color("dividerLine")
    static let textPrimary    = Color("textPrimary")
    static let textSecondary  = Color("textSecondary")
    static let textTertiary   = Color("textTertiary")
    static let btnBackground  = Color("btnBackground")   // button TEXT color
    static let btnPump        = Color("btnPump")         // #6B6B6B light / #E0E0E0 dark
    static let btnDump        = Color("btnDump")         // #6B6B6B light / #E0E0E0 dark
    static let inputSurface   = Color("inputSurface")    // 12% overlay

    // Hex initializer for colors used only in code (widget etc.)
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8)  & 0xFF) / 255.0
        let b = Double( hex        & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

// Since xtool doesn't support asset catalogs, we define colors in code.
// We resolve light/dark manually using a passed colorScheme.
struct AppColors {
    let isDark: Bool

    var background:    Color { isDark ? Color(hex: 0x000000) : Color(hex: 0xFFFFFF) }
    var divider:       Color { isDark ? Color(hex: 0x333333) : Color(hex: 0xE0E0E0) }
    var textPrimary:   Color { isDark ? Color(hex: 0xFFFFFF) : Color(hex: 0x000000) }
    var textSecondary: Color { isDark ? Color(hex: 0xB0B0B0) : Color(hex: 0x4F4F4F) }
    var textTertiary:  Color { isDark ? Color(hex: 0x808080) : Color(hex: 0x6B6B6B) }
    var btnText:       Color { isDark ? Color(hex: 0x000000) : Color(hex: 0xFFFFFF) } // text ON buttons
    var btnPump:       Color { isDark ? Color(hex: 0xE0E0E0) : Color(hex: 0x6B6B6B) }
    var btnDump:       Color { isDark ? Color(hex: 0xE0E0E0) : Color(hex: 0x6B6B6B) }
    var inputSurface:  Color { isDark ? Color(hex: 0xFFFFFF, opacity: 0.12) : Color(hex: 0x000000, opacity: 0.12) }

    // Transient tint flashed on the hero price when it ticks up/down.
    var priceUp:       Color { isDark ? Color(hex: 0x32D74B) : Color(hex: 0x0A7F4F) }
    var priceDown:     Color { isDark ? Color(hex: 0xFF453A) : Color(hex: 0xD32F3A) }

    var popupSurface:  Color { isDark ? Color(hex: 0x1E1E1E) : Color(hex: 0xFFFFFF) }
}

let coinGeckoURL = URL(string: "https://www.coingecko.com")!

// Text that follows the text size set on the iPhone. Big text grows less than small text.
private struct AppFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight

    init(size: CGFloat, weight: Font.Weight) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: size > 20 ? .largeTitle : size > 17 ? .title3 : .body)
        self.weight = weight
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight))
    }
}

extension View {
    func appFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        modifier(AppFont(size: size, weight: weight))
    }

    /// The round buttons. They grow with their text, so nothing is cut off at large text sizes.
    func filledButton(_ colors: AppColors, fill: Color? = nil) -> some View {
        buttonText()
        .foregroundColor(colors.btnText)
        .background(fill ?? colors.textPrimary, in: RoundedRectangle(cornerRadius: 24))
    }

    func outlinedButton(_ colors: AppColors) -> some View {
        buttonText()
        .foregroundColor(colors.textPrimary)
        .background(colors.inputSurface, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(colors.textPrimary.opacity(0.3), lineWidth: 1))
    }

    private func buttonText() -> some View {
        appFont(16, .medium)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 48)
    }
}

// CashApp-style press feedback: the label springs down slightly while held.
// Reused by every tappable control so the whole app feels consistent.
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())  // the whole button reacts, not only its icon or text
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

// Modern rounded-card sheet chrome. presentationCornerRadius needs iOS 16.4,
// but the deployment target is 16.0, so apply it only where available.
struct SheetChrome: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        } else {
            content
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }
}

extension View {
    func sheetChrome() -> some View { modifier(SheetChrome()) }

    // Morphs between two SF Symbols when the symbol name changes (e.g. sun ↔ moon).
    // The symbol-replace content transition is iOS 17+, so it's a no-op below that.
    @ViewBuilder
    func symbolReplaceTransition() -> some View {
        if #available(iOS 17.0, *) {
            self.contentTransition(.symbolEffect(.replace))
        } else {
            self
        }
    }
}
