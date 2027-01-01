import SwiftUI

struct MainView: View {
    @EnvironmentObject var viewModel: BitcoinViewModel
    @State private var showPumpSheet = false
    @State private var showDumpSheet = false
    @State private var showAudio      = false
    @State private var showAbout      = false
    @State private var popup: Popup? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL

    // Each alert fire launches a fresh burst of 20–30 rockets, each at a random
    // horizontal position and start delay. `burstIsPump` picks direction/art for
    // whichever alert fired most recently — no pump-over-dump priority masking.
    @State private var rockets: [RocketSpec] = []
    @State private var burstIsPump = true

    private var colors: AppColors { AppColors(isDark: viewModel.isDarkMode) }

    private var priceColor: Color {
        switch viewModel.priceDirection {
        case .up:   return colors.priceUp
        case .down: return colors.priceDown
        case .none: return colors.textPrimary
        }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                colors.background.ignoresSafeArea()

                // "Alert hit" rocket burst: a swarm of rockets crosses the screen
                // (bottom→top for pump, top→bottom for dump) at random x positions
                // and staggered start times. Placed just above the background and
                // beneath the content so each opaque square blends into the
                // background while the text/buttons it flies past cover it.
                if let img = Self.hitIcon(isPump: burstIsPump, isDark: viewModel.isDarkMode) {
                    ForEach(rockets) { spec in
                        AlertHitRocket(image: img, isPump: burstIsPump, screenSize: geo.size,
                                       xFraction: spec.xFraction, delay: spec.delay)
                    }
                }

                VStack(spacing: 0) {
                    // Main content - vertically centered above the bottom bar, scrolls when
                    // large text makes it taller than the screen
                    GeometryReader { area in
                        ScrollView {
                            content
                            .frame(maxWidth: .infinity, minHeight: area.size.height)
                        }
                    }

                    bottomBar
                }
                .ignoresSafeArea(edges: .bottom)
            }
        }
        .popup($popup, colors: colors)
        // Once after the update that made alert sounds follow silent mode
        .onAppear {
            guard viewModel.showSoundNotice else { return }
            popup = Popup(
                title: "Alert sounds now follow silent mode",
                message: "When your iPhone is on silent, price alerts no longer make a sound. You still get the notification.\n\nWant to hear every alert while the app is open? Choose \"Always play\". You can change this in Audio Settings. Alerts sent while the app is closed always follow silent mode.",
                button: "Follow silent mode",
                onButton: { viewModel.answerSoundNotice(alwaysOn: false) },
                secondButton: "Always play",
                onSecondButton: { viewModel.answerSoundNotice(alwaysOn: true) }
            )
        }
        .sheet(isPresented: $showPumpSheet) {
            PriceInputSheet(isPump: true) { popup = $0 }
            .environmentObject(viewModel)
            .sheetChrome()
        }
        .sheet(isPresented: $showDumpSheet) {
            PriceInputSheet(isPump: false) { popup = $0 }
            .environmentObject(viewModel)
            .sheetChrome()
        }
        .sheet(isPresented: $showAudio) {
            AudioSettingsView()
            .environmentObject(viewModel)
            .sheetChrome()
        }
        .sheet(isPresented: $showAbout) {
            AboutView()
            .environmentObject(viewModel)
            .sheetChrome()
        }
        // Launch a burst only when an alert *transitions* to "hit" while the
        // screen is open — not for an alert that was already latched when the
        // view appeared (avoids a spurious burst on launch).
        .onChange(of: viewModel.pumpAlertTriggered) { fired in
            if fired { launchBurst(isPump: true) }
        }
        .onChange(of: viewModel.dumpAlertTriggered) { fired in
            if fired { launchBurst(isPump: false) }
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            // Hero price display - a tap does the same as the switch below it
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                viewModel.setBitcoinStandardMode(!viewModel.isBitcoinStandardMode)
            } label: {
                Text(viewModel.formattedPrice)
                .font(.system(size: 64, weight: .thin))
                .foregroundColor(priceColor)
                .contentTransition(.numericText())
                .minimumScaleFactor(0.4)
                .lineLimit(1)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: viewModel.formattedPrice)
                .animation(.easeInOut(duration: 0.3), value: viewModel.priceDirection)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Bitcoin price: \(viewModel.spokenPrice)")
            .accessibilityHint("Switches between dollars and sats")

            unitSwitch
            .padding(.top, 8)

            Text(viewModel.lastUpdatedText)
            .appFont(14)
            .foregroundColor(colors.textSecondary)
            .padding(.top, 12)

            // CoinGecko asks for its name close to the price
            Button {
                openURL(coinGeckoURL)
            } label: {
                Text("Powered by CoinGecko")
                .appFont(14)
                .underline()
                .foregroundColor(colors.textSecondary)
                .frame(minHeight: 44)
            }
            .accessibilityAddTraits(.isLink)

            // Divider
            Rectangle()
            .fill(colors.divider)
            .frame(height: 1)
            .padding(.top, 20)
            .padding(.bottom, 24)

            Text("Set your price targets")
            .appFont(14, .medium)
            .foregroundColor(colors.textSecondary)
            .kerning(0.5)
            .padding(.bottom, 16)

            // Pump & Dump buttons side by side, below each other when the text is very large
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 24))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            layout {
                alertColumn("Set Pump Alert", status: viewModel.pumpAlertStatus, fill: colors.btnPump) {
                    showPumpSheet = true
                }
                alertColumn("Set Dump Alert", status: viewModel.dumpAlertStatus, fill: colors.btnDump) {
                    showDumpSheet = true
                }
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
    }

    private var unitSwitch: some View {
        HStack(spacing: 0) {
            unitButton("$", name: "Price in dollars", isSats: false)
            unitButton("sats", name: "Price in sats per dollar", isSats: true)
        }
        .fixedSize()
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(colors.textSecondary, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    private func unitButton(_ text: String, name: String, isSats: Bool) -> some View {
        let isSelected = viewModel.isBitcoinStandardMode == isSats
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            viewModel.setBitcoinStandardMode(isSats)
        } label: {
            Text(text)
            .appFont(16, .medium)
            .foregroundColor(isSelected ? colors.btnText : colors.textSecondary)
            .padding(.horizontal, 16)
            .frame(minWidth: 72, minHeight: 44)
            .background(isSelected ? colors.textPrimary : colors.background)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func alertColumn(
        _ title: String, status: String, fill: Color, action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 8) {
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                action()
            } label: {
                Text(title).filledButton(colors, fill: fill)
            }
            .buttonStyle(PressableButtonStyle())

            // No line break inside "2,500 sats/$": a no-break space and a word joiner
            Text(status.replacingOccurrences(of: " sats/$", with: "\u{00A0}sats/\u{2060}$"))
            .appFont(14)
            .foregroundColor(colors.textTertiary)
        }
        .frame(maxWidth: .infinity)
    }

    // Bottom bar: audio | dark mode toggle | info/about
    private var bottomBar: some View {
        HStack {
            Spacer()
            barButton("bell.badge", name: "Audio Settings") { showAudio = true }
            Spacer()
            // Shows the current theme; tap flips it
            barButton(viewModel.isDarkMode ? "moon.stars" : "sun.max",
                      name: viewModel.isDarkMode ? "Switch to light mode" : "Switch to dark mode") {
                viewModel.toggleDarkMode(!viewModel.isDarkMode)
            }
            Spacer()
            barButton("info.circle", name: "About") { showAbout = true }
            Spacer()
        }
        .frame(height: 64)
        .background(
            colors.background
            .shadow(color: colors.divider, radius: 1, y: -1)
            .ignoresSafeArea(edges: .bottom)
        )
    }

    private func barButton(_ icon: String, name: String, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: icon)
            .foregroundColor(colors.textSecondary)
            .frame(width: 48, height: 48)
            .symbolReplaceTransition()
            .animation(.easeInOut(duration: 0.25), value: icon)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(name)
    }

    // Spawns a fresh swarm of 20–30 rockets, each with a random horizontal
    // position and start delay. Reassigning `rockets` replaces any prior burst.
    private func launchBurst(isPump: Bool) {
        burstIsPump = isPump
        let count = Int.random(in: 20...30)
        rockets = (0..<count).map { _ in
            RocketSpec(xFraction: CGFloat.random(in: 0.08...0.92),
                       delay: Double.random(in: 0...2.0))
        }
    }

    // Loads the rocket variant matching the current theme. The PNGs are opaque
    // (white bg for light, black bg for dark) so they blend into the app
    // background. Resolved by file URL — the reliable path for loose bundle
    // resources (named-image lookup can miss root-level PNGs on device).
    private static func hitIcon(isPump: Bool, isDark: Bool) -> UIImage? {
        let name = "ic_\(isPump ? "pump" : "dump")_hit_\(isDark ? "dark" : "light")"
        if let url = Bundle.appResources.url(forResource: name, withExtension: "png"),
           let img = UIImage(contentsOfFile: url.path) {
            return img
        }
        return UIImage(named: name, in: Bundle.appResources, compatibleWith: nil)
    }


}

// One rocket in an alert-hit burst: appears at a random x, waits `delay`, then
// crosses the full screen height once at constant speed — bottom→top for pump
// (nose up), top→bottom for dump (nose down) — with a subtle size pulse. The art
// assets aren't oriented the same, hence the different angles.
private struct RocketSpec: Identifiable {
    let id = UUID()
    let xFraction: CGFloat   // 0…1 across the screen width
    let delay: Double        // seconds before this rocket launches
}

private struct AlertHitRocket: View {
    let image: UIImage
    let isPump: Bool
    let screenSize: CGSize
    let xFraction: CGFloat
    let delay: Double

    @State private var progress: CGFloat = 0   // 0 = start edge, 1 = far edge
    @State private var pulse = false

    private var rotation: Double { isPump ? -45 : 45 }
    private var xOffset: CGFloat { (xFraction - 0.5) * screenSize.width }

    // Offset from screen center. Pump starts below the screen and ends above it;
    // dump is the reverse. At progress 0 and 1 the rocket sits off-screen, so it
    // stays hidden before its delay and after it exits.
    private var yOffset: CGFloat {
        let edge = screenSize.height / 2 + 80
        let start = isPump ? edge : -edge
        let end = isPump ? -edge : edge
        return start + (end - start) * progress
    }

    var body: some View {
        Image(uiImage: image)
        .resizable()
        .scaledToFit()
        .frame(width: 48, height: 48)
        .rotationEffect(.degrees(rotation))
        .scaleEffect(pulse ? 1.12 : 0.9)
        .offset(x: xOffset, y: yOffset)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                withAnimation(.easeInOut(duration: 0.4).repeatForever(autoreverses: true)) { pulse = true }
                withAnimation(.linear(duration: 1.4)) { progress = 1 }
            }
        }
    }
}