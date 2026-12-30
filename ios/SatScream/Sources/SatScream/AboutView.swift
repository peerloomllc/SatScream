import SwiftUI

struct AboutView: View {
    @EnvironmentObject var viewModel: BitcoinViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var showNoWallet = false
    @State private var showLearnMore = false
    @State private var showLightningAddress = false
    @State private var noWalletOpacity = 0.0
    @State private var learnMoreOpacity = 0.0
    @State private var addressOpacity = 0.0
    @State private var showWebView = false
    @State private var popup: Popup? = nil
    @Environment(\.openURL) private var openURL

    private let lightningAddress = "peerloomllc@strike.me"
    private var colors: AppColors { AppColors(isDark: viewModel.isDarkMode) }

    // Version string - mirrors AboutActivity's dynamic version lookup
    private var versionString: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build   = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "Version \(version) (\(build))"
    }

    var body: some View {
        ZStack {
            colors.background.ignoresSafeArea()

            VStack(spacing: 0) {
                // Back button (top-left)
                HStack {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                        .foregroundColor(colors.textPrimary)
                        .frame(width: 48, height: 48)
                    }
                    .accessibilityLabel("Close")
                    .padding(.leading, 16)
                    .padding(.top, 16)
                    Spacer()
                }

                // Centered content, scrolls when the text is large
                GeometryReader { area in
                    ScrollView {
                        VStack(spacing: 0) {
                            Text("Hey there, Pleb.")
                            .appFont(20, .medium)
                            .foregroundColor(colors.textPrimary)
                            .multilineTextAlignment(.center)
                            .padding(.bottom, 16)

                            Text("Please consider donating if you receive value from this app.")
                            .appFont(16)
                            .foregroundColor(colors.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                            .padding(.bottom, 4)

                            Text("Stay humble, stack sats.")
                            .appFont(16)
                            .foregroundColor(colors.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.bottom, 24)

                            // Donate button
                            Button {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                openLightningWallet()
                            } label: {
                                Text("⚡ Donate ⚡").filledButton(colors)
                            }
                            .buttonStyle(PressableButtonStyle())
                            .accessibilityLabel("Donate")
                            .frame(maxWidth: 300)
                            .padding(.horizontal, 24)

                            // No wallet message (revealed on failed lightning open)
                            if showNoWallet {
                                Text("It looks like you may not have a compatible Bitcoin Lightning wallet installed. Consider installing one today.")
                                .appFont(14)
                                .foregroundColor(colors.textSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                                .padding(.top, 16)
                                .opacity(noWalletOpacity)
                            }

                            if showLearnMore {
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    showWebView = true
                                } label: {
                                    Text("Learn more about Lightning wallets").filledButton(colors)
                                }
                                .buttonStyle(PressableButtonStyle())
                                .frame(maxWidth: 300)
                                .padding(.horizontal, 24)
                                .padding(.top, 12)
                                .opacity(learnMoreOpacity)
                            }

                            if showLightningAddress {
                                VStack(spacing: 0) {
                                    Text("Donations can be sent to")
                                    .appFont(14)
                                    .foregroundColor(colors.textSecondary)
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        UIPasteboard.general.string = lightningAddress
                                        popup = Popup(title: "Lightning address copied", message: lightningAddress)
                                    } label: {
                                        Text(lightningAddress)
                                        .appFont(14)
                                        .foregroundColor(colors.textPrimary)
                                        .underline()
                                        .frame(minHeight: 44)
                                    }
                                    .accessibilityHint("Copies the address")
                                }
                                .padding(.horizontal, 24)
                                .padding(.top, 12)
                                .opacity(addressOpacity)
                            }

                            // Where the price comes from
                            Button {
                                openURL(coinGeckoURL)
                            } label: {
                                Text("Price data by CoinGecko")
                                .appFont(14)
                                .underline()
                                .foregroundColor(colors.textSecondary)
                                .frame(minHeight: 44)
                            }
                            .accessibilityAddTraits(.isLink)
                            .padding(.top, 32)

                            Text("If CoinGecko does not answer, the price comes from Coinbase.")
                            .appFont(14)
                            .foregroundColor(colors.textSecondary)
                            .padding(.horizontal, 24)

                            Text(versionString)
                            .appFont(14)
                            .foregroundColor(colors.textSecondary)
                            .padding(.top, 16)
                        }
                        .multilineTextAlignment(.center)
                        .padding(.vertical, 16)
                        .frame(maxWidth: .infinity, minHeight: area.size.height)
                    }
                }
            }

        }
        .popup($popup, colors: colors)
        .sheet(isPresented: $showWebView) {
            WebContentView()
            .environmentObject(viewModel)
        }
    }

    // canOpenURL is unreliable for lightning: on iOS — attempt open() and check result
    private func openLightningWallet() {
        guard let url = URL(string: "lightning:\(lightningAddress)") else {
            showNoWalletSequence()
            return
        }
        UIApplication.shared.open(url, options: [:]) { success in
            if !success {
                DispatchQueue.main.async { self.showNoWalletSequence() }
            }
        }
    }

    // Mirrors AboutActivity.showNoWalletMessages() fade-in sequence
    private func showNoWalletSequence() {
        showNoWallet = true
        withAnimation(.easeInOut(duration: 2.0)) { noWalletOpacity = 1.0 }

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            showLearnMore = true
            withAnimation(.easeInOut(duration: 2.0)) { learnMoreOpacity = 1.0 }

            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                showLightningAddress = true
                withAnimation(.easeInOut(duration: 2.0)) { addressOpacity = 1.0 }
            }
        }
    }
}
