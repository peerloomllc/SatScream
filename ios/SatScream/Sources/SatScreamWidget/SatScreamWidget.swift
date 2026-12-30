import WidgetKit
import SwiftUI
import Foundation
import AppIntents

// Shared App Group suite name — must match BitcoinViewModel
private let suiteName = "group.com.peerloomllc.satscream"

// Widget kind, shared between the configuration and the refresh intent
private let widgetKind = "SatScreamWidget"

// MARK: - Timeline Entry

struct PriceEntry: TimelineEntry {
    let date: Date
    let priceText: String
    let isDarkMode: Bool
    var isOld = false
    var updatedText: String? = nil  // when the price was fetched, only for an old price
}

// MARK: - Timeline Provider

struct PriceProvider: TimelineProvider {

    func placeholder(in context: Context) -> PriceEntry {
        PriceEntry(date: Date(), priceText: "$97,432", isDarkMode: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (PriceEntry) -> Void) {
        // Snapshots must return immediately (widget gallery, transitions), so never
        // hit the network here — render whatever price is already cached.
        completion(makeEntry(at: Date(), freshPrice: nil, fetchedAt: savedAt()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PriceEntry>) -> Void) {
        Task {
            // Fetch our own price instead of only mirroring whatever the app last wrote.
            // Without this the widget shows stale data whenever the app hasn't run
            // recently, since iOS gives the app no background price loop.
            let fresh = await PriceFetcher.fetch()
            if let fresh {
                await PriceAlerts.handleBackgroundPrice(fresh)
                NSLog("[SatScreamWidget] timeline refreshed with live price \(fresh)")
            } else {
                NSLog("[SatScreamWidget] timeline fell back to the cached price")
            }

            // iOS may not reload the widget for hours, so plan ahead for this price getting old
            // and, because the time then becomes a date, for the next day
            let now = Date()
            let fetchedAt = fresh == nil ? savedAt() : now
            let laterDates = [
                fetchedAt.addingTimeInterval(priceIsOldAfter),
                Calendar.current.startOfDay(for: now.addingTimeInterval(24 * 3600))
            ].filter { $0 > now }.sorted()
            let entries = ([now] + laterDates).map { makeEntry(at: $0, freshPrice: fresh, fetchedAt: fetchedAt) }
            // Ask for 5 min. iOS will not grant all of these - it rations reloads out of a
            // daily budget (roughly 40-70) and spends them around the times the user is
            // actually on the device. Asking often is how we get the most of that budget
            // during active use; the system throttles the rest.
            let nextUpdate = Calendar.current.date(byAdding: .minute, value: 5, to: Date())!
            completion(Timeline(entries: entries, policy: .after(nextUpdate)))
        }
    }

    private func savedAt() -> Date {
        Date(timeIntervalSince1970: UserDefaults(suiteName: suiteName)?.double(forKey: Prefs.lastUpdateAt) ?? 0)
    }

    private func makeEntry(at date: Date, freshPrice: Double?, fetchedAt: Date) -> PriceEntry {
        // If the shared container URL is nil, the App Group isn't provisioned for this
        // extension - the widget then can't see the app's data and will render
        // "Loading". Log it so the cause is visible in Console during diagnosis.
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: suiteName) == nil {
            NSLog("[SatScreamWidget] ⚠️ App Group '\(suiteName)' is not provisioned for the widget extension — cannot read shared price data.")
        }

        let defaults = UserDefaults(suiteName: suiteName)
        // Fall back to the cached price when the fetch failed (offline, API down).
        let price    = freshPrice ?? Double(defaults?.float(forKey: "LAST_PRICE") ?? 0)
        let isBSM    = defaults?.bool(forKey: "BITCOIN_STANDARD_MODE") ?? false
        let isDark   = defaults?.bool(forKey: "DARK_MODE") ?? false

        let priceText: String
        if price > 0 {
            if isBSM {
                let sats = Int64(100_000_000.0 / price)
                priceText = "\(formatCommas(sats))/$"
            } else {
                priceText = "$\(formatCommas(Int64(price)))"
            }
        } else {
            priceText = "Loading"
        }

        let isOld = price > 0 && date.timeIntervalSince(fetchedAt) >= priceIsOldAfter
        return PriceEntry(
            date: date,
            priceText: priceText,
            isDarkMode: isDark,
            isOld: isOld,
            updatedText: isOld && fetchedAt.timeIntervalSince1970 > 0 ? formatFetched(fetchedAt, on: date) : nil
        )
    }

    /// The time on the same day, the date after that
    private func formatFetched(_ fetchedAt: Date, on date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.setLocalizedDateFormatFromTemplate(
            Calendar.current.isDate(fetchedAt, inSameDayAs: date) ? "jm" : "MMMd"
        )
        return f.string(from: fetchedAt)
    }

    private func formatCommas(_ value: Int64) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        return f.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}

// MARK: - Tap-to-Refresh Intent

/// Interactive widgets (iOS 17+) are the only way to refresh on demand: iOS gives
/// widgets no "the user is looking at me" callback, so a deliberate tap is the closest
/// thing to an instant update. Reloading the timeline runs `getTimeline`, which fetches.
@available(iOS 17.0, *)
struct RefreshPriceIntent: AppIntent {
    static var title: LocalizedStringResource = "Refresh Bitcoin Price"
    static var description = IntentDescription("Fetches the current Bitcoin price for the widget.")

    // Keep it out of Shortcuts and Spotlight - it only makes sense from the widget.
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
        return .result()
    }
}

// MARK: - Widget View

struct SatScreamWidgetView: View {
    let entry: PriceEntry
    @Environment(\.widgetFamily) private var family

    // Mirror Android: #121212 dark, #FFFFFF light
    private var bgColor: Color {
        entry.isDarkMode
        ? Color(red: 0.071, green: 0.071, blue: 0.071)
        : Color.white
    }

    // Mirror Android: #E0E0E0 dark, #212121 light
    private var textColor: Color {
        entry.isDarkMode
        ? Color(red: 0.878, green: 0.878, blue: 0.878)
        : Color(red: 0.129, green: 0.129, blue: 0.129)
    }

    // Scale font to family size, matching Android's "50% of smaller dimension" heuristic
    private var fontSize: CGFloat {
        switch family {
        case .systemSmall:  return 34
        case .systemMedium: return 48
        case .systemLarge:  return 72
        default:            return 34
        }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Text(entry.priceText)
                .font(.system(size: fontSize, weight: .thin, design: .default))
                .foregroundColor(textColor.opacity(entry.isOld ? 0.7 : 1))
                .minimumScaleFactor(0.3)
                .lineLimit(1)
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            refreshButton
        }
        .overlay(alignment: .bottom) {
            if let updatedText = entry.updatedText {
                Text(updatedText)
                    .font(.system(size: 12))
                    .foregroundColor(textColor)
                    .padding(.bottom, 6)
            }
        }
        .widgetBackground(bgColor)
    }

    /// Small, deliberately fainter so it doesn't compete with the price. Tapping it
    /// refreshes in place; tapping anywhere else still opens the app as before.
    @ViewBuilder
    private var refreshButton: some View {
        if #available(iOS 17.0, *) {
            Button(intent: RefreshPriceIntent()) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(textColor.opacity(0.7))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Refresh price")
            .padding(.top, 6)
            .padding(.trailing, 8)
        }
    }
}


// Apply the background full-bleed. This must be applied directly (not wrapped in a
// custom ViewModifier) so WidgetKit recognizes it as the container background —
// otherwise iOS draws its own default (slate-gray) background in the bleed area while
// the app color only fills the inset content, producing the two-tone look.
private extension View {
    @ViewBuilder
    func widgetBackground(_ color: Color) -> some View {
        if #available(iOS 17.0, *) {
            containerBackground(color, for: .widget)
        } else {
            background(color)
        }
    }
}

// MARK: - Widget Configuration

@main
struct SatScreamWidget: Widget {
    let kind = widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PriceProvider()) { entry in
            SatScreamWidgetView(entry: entry)
        }
        .configurationDisplayName("SatScream")
        .description("Live Bitcoin price on your home screen.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}