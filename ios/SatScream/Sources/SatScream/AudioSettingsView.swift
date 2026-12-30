import SwiftUI
import UniformTypeIdentifiers

struct AudioSettingsView: View {
    @EnvironmentObject var viewModel: BitcoinViewModel
    @Environment(\.dismiss) private var dismiss

    // Single picker state — two .fileImporter modifiers on one view is a SwiftUI bug
    // where only the last one reliably opens. Use one picker + a flag instead.
    @State private var showPicker     = false
    @State private var pickingForPump = true
    @State private var popup: Popup? = nil

    private var colors: AppColors { AppColors(isDark: viewModel.isDarkMode) }

    private let audioTypes: [UTType] = [.audio, .mp3, .wav, .aiff, .mpeg4Audio]

    var body: some View {
        ZStack {
            colors.background.ignoresSafeArea()

            VStack(spacing: 0) {
                // Back button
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
                    .buttonStyle(PressableButtonStyle())
                    .padding(.leading, 16)
                    .padding(.top, 16)
                    Spacer()
                }

                ScrollView {
                    VStack(spacing: 0) {
                        Text("Audio Settings")
                        .appFont(28, .medium)
                        .foregroundColor(colors.textPrimary)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 32)

                        audioSection(
                            title: "Pump Alert Audio",
                            statusText: viewModel.pumpAudioName.map { "Using custom audio \"\($0)\"" } ?? "Using default audio",
                            isPump: true
                        )
                        .padding(.bottom, 32)

                        audioSection(
                            title: "Dump Alert Audio",
                            statusText: viewModel.dumpAudioName.map { "Using custom audio \"\($0)\"" } ?? "Using default audio",
                            isPump: false
                        )
                        .padding(.bottom, 32)

                        silentModeSection
                    }
                    .padding(24)
                }
            }
        }
        // Single fileImporter — pickingForPump flag tells the handler which section triggered it
        .fileImporter(
            isPresented: $showPicker,
            allowedContentTypes: audioTypes,
            allowsMultipleSelection: false
        ) { result in
            handleFilePick(result: result, isPump: pickingForPump)
        }
        .popup($popup, colors: colors)
    }

    private var silentModeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(
                get: { !viewModel.soundAlwaysOn },
                set: { viewModel.setSoundAlwaysOn(!$0) }
            )) {
                Text("Follow silent mode")
                .appFont(18, .medium)
                .foregroundColor(colors.textPrimary)
            }

            Text("On: no alert sound while your iPhone is on silent. You still get the notification.\n\nOff: alerts always play while the app is open. Alerts sent while the app is closed always follow silent mode.")
            .appFont(14)
            .foregroundColor(colors.textSecondary)
        }
        .padding(20)
        .background(colors.inputSurface)
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    @ViewBuilder
    private func audioSection(title: String, statusText: String, isPump: Bool) -> some View {
        let name = isPump ? "pump" : "dump"
        VStack(alignment: .leading, spacing: 12) {
            // Title row: section name + inline preview
            HStack {
                Text(title)
                .appFont(18, .medium)
                .foregroundColor(colors.textPrimary)

                Spacer()

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    viewModel.playAlertSound(isPump: isPump, preview: true)
                } label: {
                    Image(systemName: "play.fill")
                    .foregroundColor(colors.textSecondary)
                    .frame(width: 48, height: 48)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("Play \(name) sound")
            }

            Text(statusText)
            .appFont(14)
            .foregroundColor(colors.textSecondary)

            // Primary action: choose a custom sound
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                pickingForPump = isPump
                showPicker = true
            } label: {
                Text("Select Audio").filledButton(colors, fill: isPump ? colors.btnPump : colors.btnDump)
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("Select \(name) sound")

            // Secondary action: revert to bundled default
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                viewModel.resetCustomAudio(isPump: isPump)
                popup = Popup(title: "Reset to default \(name) audio")
            } label: {
                Text("Reset to default")
                .appFont(16, .medium)
                .foregroundColor(colors.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("Reset \(name) sound to default")
        }
        .padding(20)
        .background(colors.inputSurface)
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    private func handleFilePick(result: Result<[URL], Error>, isPump: Bool) {
        switch result {
        case .failure(let err):
            showError(err.localizedDescription)
        case .success(let urls):
            guard let url = urls.first else { return }
            guard url.startAccessingSecurityScopedResource() else {
                showError("Could not access the selected file.")
                return
            }
            defer { url.stopAccessingSecurityScopedResource() }

            do {
                try viewModel.saveCustomAudio(sourceURL: url, isPump: isPump)
                popup = Popup(title: isPump ? "Pump alert audio updated" : "Dump alert audio updated")
            } catch {
                showError(error.localizedDescription)
            }
        }
    }

    private func showError(_ message: String) {
        popup = Popup(title: "Could not use this audio file", message: message)
    }
}
