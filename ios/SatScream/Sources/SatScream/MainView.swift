import SwiftUI

struct MainView: View {
    @EnvironmentObject var viewModel: BitcoinViewModel
    @State private var showPumpSheet = false
    @State private var showDumpSheet = false
    @State private var showAudio      = false
    @State private var showAbout      = false
    @State private var toastMessage: String? = nil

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

                // Main content — vertically centered in available space above bottom bar
                VStack(spacing: 0) {
                    Spacer()

                    // Hero price display — tap to toggle Bitcoin Standard Mode
                    Text(viewModel.formattedPrice)
                    .font(.system(size: 64, weight: .thin))
                    .foregroundColor(priceColor)
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
                    .padding(.horizontal, 16)
                    .animation(.spring(response: 0.35, dampingFraction: 0.85), value: viewModel.formattedPrice)
                    .animation(.easeInOut(duration: 0.3), value: viewModel.priceDirection)
                    .onTapGesture {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.toggleBitcoinStandardMode()
                        let msg = viewModel.isBitcoinStandardMode
                        ? "Bitcoin Standard Mode engaged"
                        : "Fiat Mode engaged"
                        showToast(msg)
                    }

                    Text(viewModel.lastUpdatedText)
                    .font(.system(size: 10, weight: .light))
                    .foregroundColor(colors.textSecondary)
                    .padding(.top, 16)

                    // Divider
                    Rectangle()
                    .fill(colors.divider)
                    .frame(height: 1)
                    .padding(.horizontal, 24)
                    .padding(.top, 32)
                    .padding(.bottom, 24)

                    Text("Set your price targets")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(colors.textSecondary)
                    .kerning(1.5)
                    .padding(.bottom, 16)

                    // Pump & Dump buttons side by side
                    HStack(alignment: .top, spacing: 16) {
                        // Pump column
                        VStack(spacing: 8) {
                            Button {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                showPumpSheet = true
                            } label: {
                                Text("Set Pump Alert")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(colors.btnText)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(colors.btnPump)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(PressableButtonStyle())

                            Text(viewModel.pumpAlertStatus)
                            .font(.system(size: 10))
                            .foregroundColor(colors.textTertiary)
                            .multilineTextAlignment(.center)
                        }

                        // Dump column
                        VStack(spacing: 8) {
                            Button {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                showDumpSheet = true
                            } label: {
                                Text("Set Dump Alert")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(colors.btnText)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(colors.btnDump)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(PressableButtonStyle())

                            Text(viewModel.dumpAlertStatus)
                            .font(.system(size: 10))
                            .foregroundColor(colors.textTertiary)
                            .multilineTextAlignment(.center)
                        }
                    }
                    .padding(.horizontal, 24)

                    Spacer()

                    // Spacer for bottom bar height
                    Spacer().frame(height: 64)
                }
                .frame(width: geo.size.width)

                // Bottom bar: audio | dark mode toggle | info/about
                VStack {
                    Spacer()
                    ZStack {
                        colors.background
                        .frame(height: 64)
                        .shadow(color: colors.divider, radius: 1, y: -1)

                        // Three icons, evenly distributed.
                        HStack {
                            Spacer()

                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                showAudio = true
                            } label: {
                                Image(systemName: "bell.badge")
                                .foregroundColor(colors.textSecondary)
                                .frame(width: 48, height: 48)
                            }
                            .buttonStyle(PressableButtonStyle())

                            Spacer()

                            // Dark-mode toggle as a single sun/moon icon (shows the
                            // current theme; tap flips it).
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                viewModel.toggleDarkMode(!viewModel.isDarkMode)
                            } label: {
                                Image(systemName: viewModel.isDarkMode ? "moon.stars" : "sun.max")
                                .foregroundColor(colors.textSecondary)
                                .frame(width: 48, height: 48)
                                .symbolReplaceTransition()
                                .animation(.easeInOut(duration: 0.25), value: viewModel.isDarkMode)
                            }
                            .buttonStyle(PressableButtonStyle())

                            Spacer()

                            // Info/About button — opens AboutView (app info + donate).
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                showAbout = true
                            } label: {
                                Image(systemName: "info.circle")
                                .foregroundColor(colors.textSecondary)
                                .frame(width: 48, height: 48)
                            }
                            .buttonStyle(PressableButtonStyle())

                            Spacer()
                        }
                    }
                    .frame(height: 64)
                }
                .ignoresSafeArea(edges: .bottom)

                // Toast overlay
                if let msg = toastMessage {
                    VStack {
                        Spacer()
                        Text(msg)
                        .font(.system(size: 14))
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.75))
                        .cornerRadius(20)
                        .padding(.bottom, 100)
                    }
                    .transition(.opacity)
                }
            }
        }
        // Once after the update that made alert sounds follow silent mode
        .alert("Alert sounds now follow silent mode", isPresented: $viewModel.showSoundNotice) {
            Button("Follow silent mode") { viewModel.answerSoundNotice(alwaysOn: false) }
            Button("Always play") { viewModel.answerSoundNotice(alwaysOn: true) }
        } message: {
            Text("When your iPhone is on silent, price alerts no longer make a sound. You still get the notification.\n\nWant to hear every alert while the app is open? Choose \"Always play\". You can change this in Audio Settings. Alerts sent while the app is closed always follow silent mode.")
        }
        .sheet(isPresented: $showPumpSheet) {
            PriceInputSheet(isPump: true)
            .environmentObject(viewModel)
            .sheetChrome()
        }
        .sheet(isPresented: $showDumpSheet) {
            PriceInputSheet(isPump: false)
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

    private func showToast(_ message: String) {
        withAnimation { toastMessage = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            withAnimation { toastMessage = nil }
        }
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