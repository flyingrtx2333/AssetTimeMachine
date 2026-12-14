import Foundation

public enum MonthlyExpenseSyncStore {
    public static let estimateKey = "settings.monthlyExpenseEstimate.v1"
    public static let updatedAtKey = "settings.monthlyExpenseEstimate.updatedAt.v1"
    public static let dashboardMonthlyExpenseKey = "dashboard.monthlyExpense"

    public static var storageDefaults: UserDefaults {
        let args = ProcessInfo.processInfo.arguments
        #if os(macOS)
        let preview = args.contains("-macPerfStorePath")
        #elseif DEBUG && targetEnvironment(macCatalyst)
        let preview = args.contains("-macPreview")
        #elseif DEBUG && targetEnvironment(simulator)
        let preview = args.contains("-cloudDeltaProbe")
        #else
        let preview = false
        #endif
        return preview ? (UserDefaults(suiteName: previewSuiteName) ?? .standard) : .standard
    }

    private static let previewSuiteName = "com.flyingrtx.AssetTimeMachine.expense-preview.\(UUID().uuidString)"

    private struct StoredEstimate: Codable {
        var items: [MonthlyExpenseLinePayload]
        private enum CodingKeys: String, CodingKey { case items, monthlyItems, annualItems }

        init(items: [MonthlyExpenseLinePayload]) {
            self.items = items
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let decoded = try container.decodeIfPresent([MonthlyExpenseLinePayload].self, forKey: .items) {
                items = decoded
                return
            }
            let monthly = (try container.decodeIfPresent([MonthlyExpenseLinePayload].self, forKey: .monthlyItems) ?? [])
                .map { MonthlyExpenseLinePayload(id: $0.id, name: $0.name, amountText: $0.amountText, frequency: "monthly") }
            let annual = (try container.decodeIfPresent([MonthlyExpenseLinePayload].self, forKey: .annualItems) ?? [])
                .map { MonthlyExpenseLinePayload(id: $0.id, name: $0.name, amountText: $0.amountText, frequency: "annual") }
            items = monthly + annual
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(items, forKey: .items)
        }
    }

    public static func currentPayload(from defaults: UserDefaults = storageDefaults) -> MonthlyExpenseEstimatePayload? {
        guard let raw = defaults.string(forKey: estimateKey),
              let data = raw.data(using: .utf8), !data.isEmpty,
              let stored = try? JSONDecoder().decode(StoredEstimate.self, from: data) else {
            return nil
        }
        let timestamp = defaults.object(forKey: updatedAtKey) as? Double
        return MonthlyExpenseEstimatePayload(
            items: stored.items,
            updatedAt: timestamp.map(Date.init(timeIntervalSince1970:))
        )
    }

    public static func currentPreferences(from defaults: UserDefaults = storageDefaults) -> SyncedPreferences {
        SyncedPreferences(monthlyExpenseEstimate: currentPayload(from: defaults))
    }

    public static func recordLocalModification(at date: Date = .now, in defaults: UserDefaults = storageDefaults) {
        defaults.set(date.timeIntervalSince1970, forKey: updatedAtKey)
    }

    public static func applySyncedPayload(
        _ payload: MonthlyExpenseEstimatePayload?,
        in defaults: UserDefaults = storageDefaults
    ) {
        guard let payload,
              let data = try? JSONEncoder().encode(StoredEstimate(items: payload.items)),
              let encoded = String(data: data, encoding: .utf8) else {
            return
        }
        if defaults.string(forKey: estimateKey) != encoded {
            defaults.set(encoded, forKey: estimateKey)
        }
        if let updatedAt = payload.updatedAt {
            defaults.set(updatedAt.timeIntervalSince1970, forKey: updatedAtKey)
        }
        let average = monthlyAverage(of: payload.items)
        let current = defaults.object(forKey: dashboardMonthlyExpenseKey) as? Double ?? 3000
        if abs(current - average) > 0.005 {
            defaults.set(average, forKey: dashboardMonthlyExpenseKey)
        }
    }

    public static func applySyncedPreferences(
        _ preferences: SyncedPreferences,
        in defaults: UserDefaults = storageDefaults
    ) {
        applySyncedPayload(preferences.monthlyExpenseEstimate, in: defaults)
    }

    public static func monthlyAverage(of items: [MonthlyExpenseLinePayload]) -> Double {
        items.reduce(0) { sum, line in
            let amount = parsedAmount(line.amountText)
            return sum + (line.frequency == "annual" ? amount / 12 : amount)
        }
    }

    private static func parsedAmount(_ raw: String) -> Double {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        let formatter = NumberFormatter()
        formatter.locale = .current
        formatter.numberStyle = .decimal
        formatter.generatesDecimalNumbers = true
        let localized = formatter.number(from: trimmed)?.doubleValue
        let fallback = Double(trimmed.replacingOccurrences(of: "，", with: ",").replacingOccurrences(of: ",", with: ""))
        guard let value = localized ?? fallback, value.isFinite else { return 0 }
        return max(value, 0)
    }
}
