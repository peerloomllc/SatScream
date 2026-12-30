import SwiftUI

struct PriceInputSheet: View {
    @EnvironmentObject var viewModel: BitcoinViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let isPump: Bool
    /// The message for the main screen after the sheet has closed
    let onDone: (Popup) -> Void

    // Starts with the saved target. The first digit typed replaces it.
    @State private var savedInput = ""
    @State private var currentInput = ""
    @State private var replaceOnDigit = true
    @State private var popup: Popup? = nil

    private var colors: AppColors { AppColors(isDark: viewModel.isDarkMode) }
    private var hasTarget: Bool { !savedInput.isEmpty }
    private var title: String { "\(hasTarget ? "Change" : "Set") \(isPump ? "Pump" : "Dump") Alert" }

    var body: some View {
        ZStack {
            colors.background.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 0) {
                    // Title
                    Text(title)
                    .appFont(18, .medium)
                    .multilineTextAlignment(.center)
                    .foregroundColor(colors.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 16)
                    .padding(.top, 20)
                    .padding(.bottom, 12)

                    // Price display
                    Text(viewModel.formatInputDisplay(currentInput))
                    .appFont(32, .thin)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .foregroundColor(colors.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(colors.inputSurface)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)

                    // Numpad
                    numpad
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)

                    // Action buttons side by side, below each other when the text is very large
                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 12))
                        : AnyLayout(HStackLayout(spacing: 16))
                    layout {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            dismiss()
                        } label: {
                            Text("Cancel").outlinedButton(colors)
                        }
                        .buttonStyle(PressableButtonStyle())

                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            createAlert()
                        } label: {
                            Text(hasTarget ? "Save" : "Create Alert").filledButton(colors)
                        }
                        .buttonStyle(PressableButtonStyle())
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 16)

                    if hasTarget {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            removeAlert()
                        } label: {
                            Text("Remove alert").outlinedButton(colors)
                        }
                        .buttonStyle(PressableButtonStyle())
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                    }

                    Text("Alerts can be late while SatScream is closed, because iOS decides when it may check the price. Adding the widget helps.")
                    .appFont(14)
                    .foregroundColor(colors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                }
            }
        }
        .popup($popup, colors: colors)
        .onAppear {
            savedInput = viewModel.savedTarget(isPump: isPump).map(String.init) ?? ""
            currentInput = savedInput
        }
    }

    // 3-column numpad grid matching bottom_sheet_price_input.xml layout
    private var numpad: some View {
        let rows: [[String]] = [
            ["1", "2", "3"],
            ["4", "5", "6"],
            ["7", "8", "9"],
            ["C", "0", "⌫"]
        ]

        return VStack(spacing: 8) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(row, id: \.self) { key in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            handleKey(key)
                        } label: {
                            Text(key)
                            .appFont(22, key == "C" || key == "⌫" ? .medium : .light)
                            .foregroundColor(colors.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 64)
                            .background(colors.inputSurface)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(colors.textPrimary.opacity(0.2), lineWidth: 1))
                        }
                        .buttonStyle(PressableButtonStyle())
                        .accessibilityLabel(key == "C" ? "Clear" : key == "⌫" ? "Delete last digit" : key)
                    }
                }
            }
        }
    }

    private func handleKey(_ key: String) {
        switch key {
        case "C":
            currentInput = ""
        case "⌫":
            if !currentInput.isEmpty { currentInput.removeLast() }
        default:
            if replaceOnDigit { currentInput = "" }
            if currentInput.count < 10 { currentInput += key }
        }
        replaceOnDigit = false
    }

    private func createAlert() {
        guard let target = Float(currentInput), target > 0 else {
            popup = Popup(title: "No price entered", message: "Type the price for your alert first.")
            return
        }

        // Not changed: the target stays exactly as it was typed, in its own unit
        let alreadyFired = isPump ? viewModel.pumpAlertTriggered : viewModel.dumpAlertTriggered
        if currentInput == savedInput && !alreadyFired {
            dismiss()
            return
        }

        let isSats = viewModel.isBitcoinStandardMode
        // Sats per dollar falls when BTC rises
        let whenAbove = isPump != isSats
        let price = viewModel.recentPrice

        if let price, PriceAlerts.isHit(isPump: isPump, target: Double(target), targetIsSats: isSats, price: price) {
            popup = Popup(
                title: "Price already reached",
                message: "\(isSats ? "The price is" : "Bitcoin is at") \(viewModel.formatPrice(price)). Choose a \(isPump ? "pump" : "dump") target \(whenAbove ? "above" : "below") that."
            )
            return
        }

        if isPump { viewModel.setPumpAlert(value: target) } else { viewModel.setDumpAlert(value: target) }

        var message = "You get an alert when the price reaches \(viewModel.formatTarget(Int64(target))) or \(whenAbove ? "more" : "less")."
        if price == nil {
            message += "\n\nThere is no current price right now. If your target has already been passed, the alert comes with the next price."
        }
        dismiss()
        onDone(Popup(title: isPump ? "Pump alert set" : "Dump alert set", message: message))
    }

    private func removeAlert() {
        if isPump { viewModel.clearPumpAlert() } else { viewModel.clearDumpAlert() }
        dismiss()
        onDone(Popup(title: isPump ? "Pump alert removed" : "Dump alert removed"))
    }
}
