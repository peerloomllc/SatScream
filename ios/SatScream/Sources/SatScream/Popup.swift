import SwiftUI

/// The one kind of message in the app: centered, with the app's round buttons.
/// Mirrors showPopup() on Android.
struct Popup {
    var title: String
    var message: String? = nil
    var button = "OK"
    var onButton: () -> Void = {}
    var secondButton: String? = nil
    var onSecondButton: () -> Void = {}
}

extension View {
    func popup(_ popup: Binding<Popup?>, colors: AppColors) -> some View {
        accessibilityHidden(popup.wrappedValue != nil)
        .overlay {
            if let shown = popup.wrappedValue {
                PopupView(popup: shown, colors: colors) { popup.wrappedValue = nil }
            }
        }
    }
}

private struct PopupView: View {
    let popup: Popup
    let colors: AppColors
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea()

            // Scrolls only when large text makes it taller than the screen
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
            }
            .background(colors.popupSurface, in: RoundedRectangle(cornerRadius: 28))
            .frame(maxWidth: 400)
            .padding(24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onAppear { UIAccessibility.post(notification: .screenChanged, argument: nil) }
    }

    private var content: some View {
        VStack(spacing: 12) {
            Text(popup.title)
            .appFont(20, .medium)
            .foregroundColor(colors.textPrimary)
            .accessibilityAddTraits(.isHeader)

            if let message = popup.message {
                Text(message)
                .appFont(16)
                .foregroundColor(colors.textSecondary)
            }

            Button { tap(popup.onButton) } label: {
                Text(popup.button).filledButton(colors)
            }
            .buttonStyle(PressableButtonStyle())
            .padding(.top, 8)

            if let secondButton = popup.secondButton {
                Button { tap(popup.onSecondButton) } label: {
                    Text(secondButton).outlinedButton(colors)
                }
                .buttonStyle(PressableButtonStyle())
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(24)
    }

    private func tap(_ action: () -> Void) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        close()
        action()
    }
}
