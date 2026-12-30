import Foundation
import AVFoundation
import Combine
import WidgetKit

@MainActor
class BitcoinViewModel: ObservableObject {

    // MARK: - Published State
    @Published var formattedPrice: String = "Loading…"
    @Published var lastUpdatedText: String = "Last updated: —"

    // Direction of the latest real price tick (USD), briefly non-`.none` so the UI
    // can flash green/red. Always reflects BTC price movement, even in sats mode.
    enum PriceDirection { case none, up, down }
    @Published var priceDirection: PriceDirection = .none
    @Published var isDarkMode: Bool = false
    @Published var isBitcoinStandardMode: Bool = false

    @Published var pumpAlertStatus: String = "No pump alert set"
    @Published var dumpAlertStatus: String = "No dump alert set"
    @Published var pumpAlertTriggered: Bool = false
    @Published var dumpAlertTriggered: Bool = false

    @Published var pumpAudioName: String? = nil
    @Published var dumpAudioName: String? = nil
    @Published var soundAlwaysOn: Bool = false
    @Published var showSoundNotice: Bool = false

    // MARK: - Private
    private let defaults: UserDefaults
    private var currentPrice: Double? = nil
    private var timer: Timer?
    private var audioPlayer: AVAudioPlayer?

    // MARK: - Init
    init() {
        // Resolve the shared App Group store. UserDefaults(suiteName:) returns a non-nil
        // instance even when the App Group isn't entitled, so checking it for nil is not a
        // reliable signal. The shared *container URL* is nil unless the App Group is actually
        // provisioned — use that. If it's unavailable, the widget (a separate process) cannot
        // read our data, so fail loudly instead of silently writing to a private store.
        let groupAvailable = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: Prefs.suite) != nil
        if let shared = UserDefaults(suiteName: Prefs.suite), groupAvailable {
            defaults = shared
        } else {
            NSLog("[SatScream] ⚠️ App Group '\(Prefs.suite)' is NOT provisioned — the home-screen widget will not receive price updates. Enable the App Group capability on BOTH the app and the widget App IDs and ensure it is in their provisioning profiles.")
            defaults = .standard
        }
        loadPreferences()
        startPriceTimer()
    }

    // MARK: - Preferences
    private func loadPreferences() {
        isDarkMode          = defaults.bool(forKey: Prefs.darkMode)
        isBitcoinStandardMode = defaults.bool(forKey: Prefs.btcStandardMode)

        loadSavedPrice()

        loadCustomAudio(isPump: true)
        loadCustomAudio(isPump: false)
        soundAlwaysOn = defaults.bool(forKey: Prefs.soundAlwaysOn)

        // The message about silent mode is for people who had the app before that change
        if !UserDefaults.standard.bool(forKey: Prefs.welcomeShown) {
            defaults.set(true, forKey: Prefs.soundNoticeShown)
        }
        showSoundNotice = !defaults.bool(forKey: Prefs.soundNoticeShown)
    }

    /// Shows the last saved price, which the widget or a background check may have fetched
    private func loadSavedPrice() {
        let lastPrice = defaults.float(forKey: Prefs.lastPrice)
        if lastPrice > 0 {
            currentPrice = Double(lastPrice)
            formattedPrice = formatDisplay(price: Double(lastPrice))
            updateLastUpdatedText()
        }
        updateAlertStatusDisplay()
    }

    private func updateLastUpdatedText() {
        let savedAt = defaults.double(forKey: Prefs.lastUpdateAt)
        guard savedAt > 0 else {
            lastUpdatedText = "Waiting for update..."
            return
        }
        let date = Date(timeIntervalSince1970: savedAt)
        if Date().timeIntervalSince(date) > priceIsOldAfter {
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = Locale(identifier: "en_US")
            lastUpdatedText = "Last updated: \(formatter.localizedString(for: date, relativeTo: Date()))"
        } else {
            lastUpdatedText = "Last updated: \(formatTime(date))"
        }
    }

    // MARK: - Timer
    func startPriceTimer() {
        guard timer == nil else { return }
        loadSavedPrice()
        // Fetch immediately, then every 60 seconds (mirrors Android BitcoinService)
        Task { await fetchBitcoinPrice() }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { await self?.fetchBitcoinPrice() }
        }
    }

    func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Price Fetching
    func fetchBitcoinPrice() async {
        // Primary: CoinGecko
        let primaryURL = URL(string: "https://api.coingecko.com/api/v3/simple/price?ids=bitcoin&vs_currencies=usd")!
        if let price = await fetchFromCoinGecko(url: primaryURL) {
            await handlePriceUpdate(price)
            return
        }
        // Secondary: Coinbase
        let secondaryURL = URL(string: "https://api.coinbase.com/v2/prices/BTC-USD/spot")!
        if let price = await fetchFromCoinbase(url: secondaryURL) {
            await handlePriceUpdate(price)
            return
        }
        // No new price, so the shown age has grown
        updateLastUpdatedText()
    }

    private func fetchFromCoinGecko(url: URL) async -> Double? {
        struct Response: Codable {
            let bitcoin: BitcoinData
            struct BitcoinData: Codable { let usd: Double }
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let decoded = try JSONDecoder().decode(Response.self, from: data)
            return decoded.bitcoin.usd
        } catch { return nil }
    }

    private func fetchFromCoinbase(url: URL) async -> Double? {
        struct Response: Codable {
            let data: PriceData
            struct PriceData: Codable { let amount: String }
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let decoded = try JSONDecoder().decode(Response.self, from: data)
            return Double(decoded.data.amount)
        } catch { return nil }
    }

    private func handlePriceUpdate(_ price: Double) async {
        let previousPrice = currentPrice
        currentPrice = price

        // Flash the hero price green/red on a real change, then settle back.
        if let prev = previousPrice, price != prev {
            priceDirection = price > prev ? .up : .down
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 700_000_000)
                self?.priceDirection = .none
            }
        }

        // Save to UserDefaults
        defaults.set(Float(price), forKey: Prefs.lastPrice)
        defaults.set(Date().timeIntervalSince1970, forKey: Prefs.lastUpdateAt)

        // Update UI
        formattedPrice  = formatDisplay(price: price)
        updateLastUpdatedText()

        // Check alerts before the widget reloads, so it doesn't send the same alert again
        checkAlerts(price: price)

        // Reload widget so home screen price stays current
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Display Formatting
    func formatDisplay(price: Double) -> String {
        if isBitcoinStandardMode {
            let satsPerDollar = Int64(100_000_000.0 / price)
            return "\(formatWithCommas(satsPerDollar))/$"
        } else {
            return "$\(formatWithCommas(Int64(price)))"
        }
    }

    private func formatWithCommas(_ value: Int64) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    private func formatTime(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "hh:mm:ss a"
        fmt.locale = Locale(identifier: "en_US")
        return fmt.string(from: date)
    }

    // MARK: - Alert Checking
    private func checkAlerts(price: Double) {
        for hit in PriceAlerts.check(price: price, defaults: defaults) {
            Task { await PriceAlerts.notify(hit, sound: .default) }
            playAlertSound(isPump: hit.isPump)
        }
        updateAlertStatusDisplay()
    }

    // MARK: - Alert Status Display
    func updateAlertStatusDisplay() {
        let pumpTarget = defaults.float(forKey: Prefs.pumpTarget)
        let dumpTarget = defaults.float(forKey: Prefs.dumpTarget)
        let pumpTriggered = defaults.bool(forKey: Prefs.pumpTriggered)
        let dumpTriggered = defaults.bool(forKey: Prefs.dumpTriggered)
        let pumpWasBitcoinMode = defaults.bool(forKey: Prefs.pumpIsBitcoinMode)
        let dumpWasBitcoinMode = defaults.bool(forKey: Prefs.dumpIsBitcoinMode)
        let lastPrice = Double(defaults.float(forKey: Prefs.lastPrice))

        self.pumpAlertTriggered = pumpTriggered
        self.dumpAlertTriggered = dumpTriggered

        // Pump status
        if pumpTarget > 0 {
            if pumpTriggered {
                if isBitcoinStandardMode {
                    let sats = Int64(100_000_000.0 / lastPrice)
                    pumpAlertStatus = "PUMP HIT: \(formatWithCommas(sats)) sats/$"
                } else {
                    pumpAlertStatus = "PUMP HIT: $\(formatWithCommas(Int64(lastPrice)))"
                }
            } else {
                if isBitcoinStandardMode {
                    if pumpWasBitcoinMode {
                        pumpAlertStatus = "Pump alert: \(formatWithCommas(Int64(pumpTarget))) sats/$"
                    } else {
                        let sats = Int64(100_000_000.0 / Double(pumpTarget))
                        pumpAlertStatus = "Pump alert: \(formatWithCommas(sats)) sats/$"
                    }
                } else {
                    if pumpWasBitcoinMode {
                        let usd = 100_000_000.0 / Double(pumpTarget)
                        pumpAlertStatus = "Pump alert: $\(formatWithCommas(Int64(usd)))"
                    } else {
                        pumpAlertStatus = "Pump alert: $\(formatWithCommas(Int64(pumpTarget)))"
                    }
                }
            }
        } else {
            pumpAlertStatus = "No pump alert set"
        }

        // Dump status
        if dumpTarget > 0 {
            if dumpTriggered {
                if isBitcoinStandardMode {
                    let sats = Int64(100_000_000.0 / lastPrice)
                    dumpAlertStatus = "DUMP HIT: \(formatWithCommas(sats)) sats/$"
                } else {
                    dumpAlertStatus = "DUMP HIT: $\(formatWithCommas(Int64(lastPrice)))"
                }
            } else {
                if isBitcoinStandardMode {
                    if dumpWasBitcoinMode {
                        dumpAlertStatus = "Dump alert: \(formatWithCommas(Int64(dumpTarget))) sats/$"
                    } else {
                        let sats = Int64(100_000_000.0 / Double(dumpTarget))
                        dumpAlertStatus = "Dump alert: \(formatWithCommas(sats)) sats/$"
                    }
                } else {
                    if dumpWasBitcoinMode {
                        let usd = 100_000_000.0 / Double(dumpTarget)
                        dumpAlertStatus = "Dump alert: $\(formatWithCommas(Int64(usd)))"
                    } else {
                        dumpAlertStatus = "Dump alert: $\(formatWithCommas(Int64(dumpTarget)))"
                    }
                }
            }
        } else {
            dumpAlertStatus = "No dump alert set"
        }
    }

    // MARK: - Set Alerts
    func setPumpAlert(value: Float) {
        defaults.set(value, forKey: Prefs.pumpTarget)
        defaults.set(false, forKey: Prefs.pumpTriggered)
        defaults.set(isBitcoinStandardMode, forKey: Prefs.pumpIsBitcoinMode)
        updateAlertStatusDisplay()
    }

    func setDumpAlert(value: Float) {
        defaults.set(value, forKey: Prefs.dumpTarget)
        defaults.set(false, forKey: Prefs.dumpTriggered)
        defaults.set(isBitcoinStandardMode, forKey: Prefs.dumpIsBitcoinMode)
        updateAlertStatusDisplay()
    }

    func clearPumpAlert() {
        defaults.removeObject(forKey: Prefs.pumpTarget)
        defaults.removeObject(forKey: Prefs.pumpTriggered)
        pumpAlertStatus = "No pump alert set"
        pumpAlertTriggered = false
    }

    func clearDumpAlert() {
        defaults.removeObject(forKey: Prefs.dumpTarget)
        defaults.removeObject(forKey: Prefs.dumpTriggered)
        dumpAlertStatus = "No dump alert set"
        dumpAlertTriggered = false
    }

    /// The saved target in the unit on screen, converted if it was typed in the other one
    func savedTarget(isPump: Bool) -> Int64? {
        let target = Double(defaults.float(forKey: isPump ? Prefs.pumpTarget : Prefs.dumpTarget))
        guard target > 0 else { return nil }
        let isSats = defaults.bool(forKey: isPump ? Prefs.pumpIsBitcoinMode : Prefs.dumpIsBitcoinMode)
        return Int64(isSats == isBitcoinStandardMode ? target : 100_000_000.0 / target)
    }

    /// The last price, or nil when there is none or it is too old to compare a target with
    var recentPrice: Double? {
        let savedAt = Date(timeIntervalSince1970: defaults.double(forKey: Prefs.lastUpdateAt))
        guard let price = currentPrice, Date().timeIntervalSince(savedAt) <= priceIsOldAfter else { return nil }
        return price
    }

    func formatPrice(_ price: Double) -> String {
        formatTarget(Int64(isBitcoinStandardMode ? 100_000_000.0 / price : price))
    }

    func formatTarget(_ value: Int64) -> String {
        isBitcoinStandardMode ? "\(formatWithCommas(value)) sats/$" : "$\(formatWithCommas(value))"
    }

    // MARK: - Display Format for Input (mirrors Android showPriceInputBottomSheet)
    func formatInputDisplay(_ input: String) -> String {
        guard !input.isEmpty else {
            return isBitcoinStandardMode ? "0/$" : "$0"
        }
        let number = Int64(input) ?? 0
        let commas = formatWithCommas(number)
        return isBitcoinStandardMode ? "\(commas)/$" : "$\(commas)"
    }

    // MARK: - Dollars or Sats
    func setBitcoinStandardMode(_ on: Bool) {
        guard on != isBitcoinStandardMode else { return }
        isBitcoinStandardMode = on
        defaults.set(on, forKey: Prefs.btcStandardMode)
        if let price = currentPrice {
            formattedPrice = formatDisplay(price: price)
        }
        updateAlertStatusDisplay()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The price as VoiceOver reads it
    var spokenPrice: String {
        guard let price = currentPrice, isBitcoinStandardMode else { return formattedPrice }
        return "\(formatWithCommas(Int64(100_000_000.0 / price))) sats per dollar"
    }

    // MARK: - Dark Mode
    func toggleDarkMode(_ value: Bool) {
        isDarkMode = value
        defaults.set(value, forKey: Prefs.darkMode)
        // Repaint the home-screen widget so it tracks the app theme immediately, rather than
        // staying stale until the next price fetch.
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Audio
    /// An alert follows the ring/silent switch unless the user chose "Always play".
    /// The play button in Audio Settings is always audible.
    func playAlertSound(isPump: Bool, preview: Bool = false) {
        // Activate the session: without this an AVAudioPlayer often produces no sound.
        // Both categories let music go on, .playback turns it down for the sound.
        let session = AVAudioSession.sharedInstance()
        if soundAlwaysOn || preview {
            try? session.setCategory(.playback, mode: .default, options: [.duckOthers])
        } else {
            try? session.setCategory(.ambient, mode: .default, options: [])
        }
        try? session.setActive(true)

        let assetName = isPump ? "pump" : "dump"
        let custom = try? AVAudioPlayer(contentsOf: CustomSound.url(isPump: isPump))
        let standard = Bundle.appResources.url(forResource: assetName, withExtension: "wav")
        guard let player = custom ?? standard.flatMap({ try? AVAudioPlayer(contentsOf: $0) }) else { return }

        audioPlayer = player
        player.play()

        // Give music its volume back when the sound is done
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((player.duration + 0.3) * 1_000_000_000))
            guard self?.audioPlayer === player else { return }
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func setSoundAlwaysOn(_ value: Bool) {
        soundAlwaysOn = value
        defaults.set(value, forKey: Prefs.soundAlwaysOn)
    }

    func answerSoundNotice(alwaysOn: Bool) {
        setSoundAlwaysOn(alwaysOn)
        defaults.set(true, forKey: Prefs.soundNoticeShown)
        showSoundNotice = false
    }

    // MARK: - Custom Audio Management
    func saveCustomAudio(sourceURL: URL, isPump: Bool) throws {
        // Check duration (5 seconds max, mirrors Android)
        let asset = try AVAudioPlayer(contentsOf: sourceURL)
        guard asset.duration <= 5.0 else {
            throw AudioError.tooLong(Int(asset.duration))
        }

        try convertAudio(sourceURL, isPump: isPump)
        setCustomAudioName(sourceURL.lastPathComponent, isPump: isPump)
    }

    func resetCustomAudio(isPump: Bool) {
        try? FileManager.default.removeItem(at: CustomSound.url(isPump: isPump))
        setCustomAudioName(nil, isPump: isPump)
    }

    private func setCustomAudioName(_ name: String?, isPump: Bool) {
        // Setting nil removes the entry
        defaults.set(name, forKey: isPump ? Prefs.customPumpAudioName : Prefs.customDumpAudioName)
        if isPump { pumpAudioName = name } else { dumpAudioName = name }
    }

    /// Up to 1.0.9 the sound was kept in Documents under a saved path that an update could break.
    /// The file itself is still there, so it is moved to its new place. A name without a file is
    /// cleared, so the settings show what will really play.
    private func loadCustomAudio(isPump: Bool) {
        guard let name = defaults.string(forKey: isPump ? Prefs.customPumpAudioName : Prefs.customDumpAudioName)
        else { return }

        if !FileManager.default.fileExists(atPath: CustomSound.url(isPump: isPump).path) {
            let old = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
                .appendingPathComponent(isPump ? "custom_pump_audio.wav" : "custom_dump_audio.wav")
            do {
                try convertAudio(old, isPump: isPump)
                try? FileManager.default.removeItem(at: old)
            } catch {
                NSLog("[SatScream] custom sound not found: \(error.localizedDescription)")
                setCustomAudioName(nil, isPump: isPump)
                return
            }
        }
        setCustomAudioName(name, isPump: isPump)
    }

    /// Saves any audio file as 16-bit PCM. iOS plays only a few formats in a notification.
    private func convertAudio(_ source: URL, isPump: Bool) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(input.length)) else {
            throw AudioError.unreadable
        }
        try input.read(into: buffer)

        let dest = CustomSound.url(isPump: isPump)
        try FileManager.default.createDirectory(
            at: dest.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let output = try AVAudioFile(
            forWriting: dest,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false
            ],
            commonFormat: format.commonFormat,
            interleaved: format.isInterleaved
        )
        try output.write(from: buffer)
    }

    enum AudioError: LocalizedError {
        case tooLong(Int)
        case unreadable
        var errorDescription: String? {
            switch self {
            case .tooLong(let sec): return "Audio file too long (\(sec)s). Maximum is 5 seconds."
            case .unreadable:       return "This audio file can't be used."
            }
        }
    }
}
