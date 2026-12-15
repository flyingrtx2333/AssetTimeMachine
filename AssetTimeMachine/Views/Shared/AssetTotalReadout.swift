import SwiftUI

/// Use the same currency hierarchy on the dashboard and historical balances.
struct AssetTotalReadout: View {
    let totalAmount: Double
    let amountsVisible: Bool

    var body: some View {
        Text(amountsVisible ? formattedAmount : AttributedString("••••••"))
            .font(.system(size: 41, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(AssetTheme.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private var formattedAmount: AttributedString {
        var result = AttributedString(totalAmount.currencyString())
        if let decimal = AppFormatterCache.currencyFormatter(code: "CNY").currencyDecimalSeparator,
           let range = result.range(of: decimal, options: .backwards) {
            result[range.lowerBound...].font = .system(size: 28, weight: .semibold, design: .rounded)
        }
        if let firstDigit = result.characters.firstIndex(where: { $0.isNumber }) {
            result[..<firstDigit].font = .system(size: 28, weight: .semibold, design: .rounded)
        }
        return result
    }
}
