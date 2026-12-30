import Foundation
import UserNotifications

// Compiled into both the app and the widget extension. The file in Sources/SatScreamWidget
// is a symlink to this one.

// Mirrors Android's SharedPreferences "BitcoinPrefs" keys exactly
enum Prefs {
    static let suite             = "group.com.peerloomllc.satscream"  // App Group — shared with widget

    static let welcomeShown      = "WELCOME_SHOWN"
    static let darkMode          = "DARK_MODE"
    static let lastPrice         = "LAST_PRICE"
    static let lastUpdateAt      = "LAST_UPDATE_AT"  // seconds since 1970, when lastPrice was fetched
    static let btcStandardMode   = "BITCOIN_STANDARD_MODE"

    static let pumpTarget        = "TARGET_PRICE_PUMP"
    static let dumpTarget        = "TARGET_PRICE_DUMP"
    static let pumpTriggered     = "PUMP_ALERT_TRIGGERED"
    static let dumpTriggered     = "DUMP_ALERT_TRIGGERED"
    static let pumpIsBitcoinMode = "PUMP_ALERT_IS_BITCOIN_MODE"
    static let dumpIsBitcoinMode = "DUMP_ALERT_IS_BITCOIN_MODE"

    static let customPumpAudioName = "CUSTOM_PUMP_AUDIO_NAME"
    static let customDumpAudioName = "CUSTOM_DUMP_AUDIO_NAME"

    static let soundAlwaysOn     = "SOUND_ALWAYS_ON"     // false (default): follow silent mode
    static let soundNoticeShown  = "SOUND_NOTICE_SHOWN"  // the one-time message was answered
}

/// How long a price still looks current
let priceIsOldAfter: TimeInterval = 15 * 60

// MARK: - Custom Sounds

enum CustomSound {

    /// Where a custom alert sound is kept. A notification finds it here by name, also when the
    /// widget sends it. Always ask for this path and never save it: iOS can move the folder
    /// when the app updates.
    static func url(isPump: Bool) -> URL {
        let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Prefs.suite)
        return (group ?? URL(fileURLWithPath: NSHomeDirectory()))
            .appendingPathComponent("Library/Sounds", isDirectory: true)
            .appendingPathComponent(isPump ? "custom_pump_audio.caf" : "custom_dump_audio.caf")
    }

    static func forNotification(isPump: Bool) -> UNNotificationSound {
        let custom = url(isPump: isPump)
        let name = FileManager.default.fileExists(atPath: custom.path)
            ? custom.lastPathComponent
            : (isPump ? "pump.wav" : "dump.wav")
        return UNNotificationSound(named: UNNotificationSoundName(name))
    }
}

// MARK: - Alerts

enum PriceAlerts {

    struct Hit {
        let isPump: Bool
        let priceText: String
    }

    /// Compares both targets with the price, each in the unit it was typed in, and returns
    /// the alerts that just fired. A fired alert stays silent until the price has moved 1%
    /// back. Mirrors PriceAlert.kt on Android.
    @MainActor
    static func check(price: Double, defaults: UserDefaults) -> [Hit] {
        guard price > 0 else { return [] }
        return [true, false].compactMap { isPump in
            let target = Double(defaults.float(forKey: isPump ? Prefs.pumpTarget : Prefs.dumpTarget))
            guard target > 0 else { return nil }

            let targetIsSats = defaults.bool(forKey: isPump ? Prefs.pumpIsBitcoinMode : Prefs.dumpIsBitcoinMode)
            let triggeredKey = isPump ? Prefs.pumpTriggered : Prefs.dumpTriggered
            let triggered    = defaults.bool(forKey: triggeredKey)

            let value        = targetIsSats ? 100_000_000.0 / price : price
            let hitWhenAbove = isPump != targetIsSats
            let hit          = isHit(isPump: isPump, target: target, targetIsSats: targetIsSats, price: price)
            let movedAway    = hitWhenAbove ? value < target * 0.99 : value > target * 1.01

            if hit && !triggered {
                defaults.set(true, forKey: triggeredKey)
                return Hit(isPump: isPump, priceText: priceText(price, defaults: defaults))
            }
            if movedAway && triggered {
                defaults.set(false, forKey: triggeredKey)
            }
            return nil
        }
    }

    /// Sats per dollar falls when BTC rises, so a pump target in sats is hit from above
    static func isHit(isPump: Bool, target: Double, targetIsSats: Bool, price: Double) -> Bool {
        let value = targetIsSats ? 100_000_000.0 / price : price
        return isPump != targetIsSats ? value >= target : value <= target
    }

    static func notify(_ hit: Hit, sound: UNNotificationSound) async {
        let content = UNMutableNotificationContent()
        content.title = hit.isPump ? "PUMP ALERT!" : "DUMP ALERT!"
        content.body  = "\(hit.isPump ? "PUMPING!" : "DUMPING!") \(hit.priceText)"
        content.sound = sound

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        do {
            try await UNUserNotificationCenter.current().add(request)
        } catch {
            NSLog("[SatScream] alert notification failed: \(error.localizedDescription)")
        }
    }

    /// Saves a price fetched while the app is closed, so the app opens on it, and sends any
    /// alert it sets off. Without permission to notify, the alert is left for the app itself.
    static func handleBackgroundPrice(_ price: Double) async {
        guard let defaults = UserDefaults(suiteName: Prefs.suite) else { return }

        defaults.set(Float(price), forKey: Prefs.lastPrice)
        defaults.set(Date().timeIntervalSince1970, forKey: Prefs.lastUpdateAt)

        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized else { return }
        for hit in await check(price: price, defaults: defaults) {
            // No audio player while the app is closed: the notification carries the sound
            await notify(hit, sound: CustomSound.forNotification(isPump: hit.isPump))
        }
    }

    /// The alert text follows the unit on screen
    private static func priceText(_ price: Double, defaults: UserDefaults) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        func commas(_ value: Int64) -> String { formatter.string(from: NSNumber(value: value)) ?? "\(value)" }

        return defaults.bool(forKey: Prefs.btcStandardMode)
            ? "\(commas(Int64(100_000_000.0 / price))) sats/$"
            : "BTC: $\(commas(Int64(price)))"
    }
}

// MARK: - Price Fetching

/// Mirrors BitcoinViewModel's fetch: CoinGecko first, Coinbase spot as fallback.
/// Used by the widget and by the app's background refresh.
enum PriceFetcher {

    /// Widget extensions are killed if a timeline takes too long, so cap the wait
    /// well under that and let the cached price cover a timeout.
    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest  = 8
        cfg.timeoutIntervalForResource = 8
        return URLSession(configuration: cfg)
    }()

    static func fetch() async -> Double? {
        let primary = URL(string: "https://api.coingecko.com/api/v3/simple/price?ids=bitcoin&vs_currencies=usd")!
        if let price = await coinGecko(primary) { return price }

        let secondary = URL(string: "https://api.coinbase.com/v2/prices/BTC-USD/spot")!
        return await coinbase(secondary)
    }

    private static func coinGecko(_ url: URL) async -> Double? {
        struct Response: Codable {
            let bitcoin: BitcoinData
            struct BitcoinData: Codable { let usd: Double }
        }
        do {
            let (data, _) = try await session.data(from: url)
            return try JSONDecoder().decode(Response.self, from: data).bitcoin.usd
        } catch {
            NSLog("[SatScream] CoinGecko fetch failed: \(error.localizedDescription)")
            return nil
        }
    }

    private static func coinbase(_ url: URL) async -> Double? {
        struct Response: Codable {
            let data: PriceData
            struct PriceData: Codable { let amount: String }
        }
        do {
            let (data, _) = try await session.data(from: url)
            return Double(try JSONDecoder().decode(Response.self, from: data).data.amount)
        } catch {
            NSLog("[SatScream] Coinbase fetch failed: \(error.localizedDescription)")
            return nil
        }
    }
}
