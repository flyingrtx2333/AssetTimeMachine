import AssetTimeMachineBacktestCore
import SwiftUI
import SwiftData
import Charts
import UIKit
import Combine

import UniformTypeIdentifiers


struct RecordHeroMetric: View {
    let title: String
    let value: String
    let valueColor: Color
    var protectsValue = true

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(AppLocalization.string(title))
                .font(AppTypography.microLabel)
                .foregroundStyle(AssetTheme.textSecondary.opacity(0.84))

            Text(value)
                .financialPrivacy(protectsValue)
                .font(AppTypography.microValue)
                .foregroundStyle(valueColor)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

struct RecordSnapshotSections: View {
    let layout: SnapshotListLayout
    var highlightedItemID: UUID? = nil
    let onEdit: (AssetItem) -> Void
    let onEditValue: (AssetItem) -> Void
    var onDelete: ((AssetItem) -> Void)? = nil
    var showsZeroBalanceAssets: Bool = true
    var marketLogoRevision: Int = 0
    var isReadOnly: Bool = false
    var onReadOnlyEdit: ((AssetEntry) -> Void)? = nil

    private func visibleItems(in items: [AssetItem]) -> [AssetItem] {
        return items.filter { item in
            AssetRecordingOnboardingGate.shouldShowRecordItem(
                showsZeroBalanceAssets: showsZeroBalanceAssets,
                resolvedAmount: layout.displayEntriesByItemID[item.id]?.resolvedAmount ?? 0,
                isHighlighted: item.id == highlightedItemID
            )
        }
    }

    var body: some View {
        let _ = marketLogoRevision
        ForEach(layout.nonLiabilityCategoryItems) { categoryItems in
            let items = visibleItems(in: categoryItems.items)
            if !items.isEmpty {
                RecordLedgerSection(
                    category: categoryItems.category,
                    items: items,
                    snapshotEntriesByItemID: layout.displayEntriesByItemID,
                    highlightedItemID: highlightedItemID,
                    onEdit: onEdit,
                    onEditValue: onEditValue,
                    onDelete: onDelete,
                    isReadOnly: isReadOnly,
                    onReadOnlyEdit: onReadOnlyEdit
                )
            }
        }

        ForEach(layout.liabilityCategoryItems) { categoryItems in
            let items = visibleItems(in: categoryItems.items)
            if !items.isEmpty {
                RecordLedgerSection(
                    category: categoryItems.category,
                    items: items,
                    snapshotEntriesByItemID: layout.displayEntriesByItemID,
                    highlightedItemID: highlightedItemID,
                    onEdit: onEdit,
                    onEditValue: onEditValue,
                    onDelete: onDelete,
                    isReadOnly: isReadOnly,
                    onReadOnlyEdit: onReadOnlyEdit
                )
            }
        }
    }
}

struct RecordPageHero: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let snapshot: AssetSnapshot
    let totalAssets: Double
    let netAssets: Double
    let totalLiabilities: Double
    var showsActionChips: Bool = true
    var showsZeroBalanceAssets: Bool = true
    var onToggleZeroBalanceAssets: () -> Void = {}
    var onOpenHistory: () -> Void = {}
    let onAddAsset: () -> Void

    private var netAssetColor: Color {
        netAssets < 0 ? AssetTheme.negative : AssetTheme.textPrimary
    }

    private var totalAssetText: Text {
        let amount = totalAssets.currencyString()
        guard let dotIndex = amount.lastIndex(of: ".") else {
            return Text(amount)
                .font(AppTypography.pageHero)
        }

        let major = String(amount[..<dotIndex])
        let minor = String(amount[dotIndex...])
        return Text(major)
            .font(AppTypography.pageHero)
        + Text(minor)
            .font(AppTypography.pageHeroMinor)
            .baselineOffset(1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 14))) {
                Text(AppLocalization.string("记录"))
                    .font(AppTypography.sheetTitle)
                    .foregroundStyle(AssetTheme.textPrimary)

                Spacer(minLength: 12)

                if showsActionChips {
                    HStack(spacing: 4) {
                        AmountPrivacyButton().frame(width: 44, height: 44).foregroundStyle(AssetTheme.goldSoft)
                        Button(action: onToggleZeroBalanceAssets) {
                            Image(systemName: showsZeroBalanceAssets ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(showsZeroBalanceAssets ? AssetTheme.goldSoft : AssetTheme.textSecondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(AppLocalization.string(
                            showsZeroBalanceAssets ? "隐藏零资产" : "显示零资产"
                        ))

                        Button(action: onOpenHistory) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(AssetTheme.goldSoft)
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(AppLocalization.string("历史记录"))

                        Button(action: onAddAsset) {
                            Image(systemName: "plus")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(AssetTheme.goldSoft)
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(AppLocalization.string("新增资产"))
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            }

            Text(AppLocalization.string("总资产"))
                .font(AppTypography.fieldLabel)
                .tracking(0.2)
                .foregroundStyle(AssetTheme.textSecondary.opacity(0.92))

            totalAssetText
                .financialPrivacy()
                .font(AppTypography.pageHero)
                .foregroundStyle(
                    LinearGradient(
                        colors: [AssetTheme.textPrimary, AssetTheme.goldSoft.opacity(0.84)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.74)
                .fixedSize(horizontal: false, vertical: true)
                .monospacedDigit()

            (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 12))) {
                RecordHeroMetric(
                    title: AppLocalization.string("净资产"),
                    value: netAssets.currencyString(),
                    valueColor: netAssetColor
                )
                .frame(maxWidth: .infinity, alignment: .leading)

                RecordHeroMetric(
                    title: AppLocalization.string("负债"),
                    value: totalLiabilities.currencyString(),
                    valueColor: AssetTheme.negative.opacity(0.94)
                )
                .frame(maxWidth: .infinity, alignment: .leading)

                RecordHeroMetric(
                    title: AppLocalization.string("日期"),
                    value: snapshot.date.recordDateString,
                    valueColor: AssetTheme.textPrimary,
                    protectsValue: false
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [AssetTheme.border.opacity(0.45), AssetTheme.border.opacity(0.12)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 1)
                .padding(.top, 6)
        }
        .padding(.bottom, 2)
    }
}

struct AssetItemGlyph: View {
    let item: AssetItem
    var accent: Color = AssetTheme.goldSoft
    var size: CGFloat = 11

    private var resolvedIconKey: String {
        AssetItemService.resolvedIconKey(for: item)
    }

    private var marketAssetSectionID: String {
        let parts = resolvedIconKey.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        return parts.count == 3 ? parts[1] : "other"
    }

    var body: some View {
        if let symbol = item.marketAssetSymbol, resolvedIconKey.hasPrefix("market_asset|") {
            MarketAssetLogoView(
                symbol: symbol,
                sectionID: marketAssetSectionID,
                title: item.name,
                size: size + 7
            )
        } else {
            Image(systemName: AssetItemService.displaySymbolName(for: item))
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(accent)
                .frame(width: size + 3, height: size + 3)
        }
    }
}

struct RecordEntryGlyph: View {
    let item: AssetItem
    let tint: Color
    var glyphSize: CGFloat = 10

    var body: some View {
        if item.marketAssetSymbol != nil {
            AssetItemGlyph(item: item, accent: tint, size: 16)
                .frame(width: 32, height: 32)
        } else {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.12))
                AssetItemGlyph(item: item, accent: tint, size: 13)
            }
            .frame(width: 32, height: 32)
        }
    }
}

struct RecordSectionHeader: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title: String
    let amount: String
    var amountColor: Color = AssetTheme.textPrimary
    var accent: Color = AssetTheme.goldSoft

    var body: some View {
        (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))) {
            Text(AppLocalization.string(title))
                .font(AppTypography.blockTitle)
                .foregroundStyle(accent)
                .lineLimit(2)

            Rectangle()
                .fill(accent.opacity(0.34))
                .frame(maxWidth: .infinity)
                .frame(height: 1)

            Text(amount)
                .financialPrivacy()
                .font(AppTypography.bodyStrong)
                .monospacedDigit()
                .foregroundStyle(amountColor)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.82)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct RecordLedgerSection: View {
    let category: AssetCategory
    let items: [AssetItem]
    let snapshotEntriesByItemID: [UUID: AssetEntry]
    let highlightedItemID: UUID?
    let onEdit: (AssetItem) -> Void
    let onEditValue: (AssetItem) -> Void
    var onDelete: ((AssetItem) -> Void)? = nil
    var isReadOnly: Bool = false
    var onReadOnlyEdit: ((AssetEntry) -> Void)? = nil
    @State private var draggedItemID: UUID?

    private var accent: Color {
        switch category.group {
        case .financial: AssetTheme.positive
        case .physical: AssetTheme.accentBlue
        case .liability: AssetTheme.negative
        }
    }

    private var categoryTotal: Double {
        items.reduce(0) { result, item in
            result + (snapshotEntriesByItemID[item.id]?.resolvedAmount ?? 0)
        }
    }

    var body: some View {
        Section {
            ForEach(items) { item in
                ReorderableRecordCell(
                    category: category,
                    item: item,
                    draggedItemID: $draggedItemID,
                    allowsReorder: !isReadOnly
                ) {
                    RecordLedgerRow(
                        item: item,
                        snapshotEntry: snapshotEntriesByItemID[item.id],
                        accent: accent,
                        isHighlighted: item.id == highlightedItemID,
                        onEdit: { onEdit(item) },
                        onEditValue: { onEditValue(item) },
                        isReadOnly: isReadOnly,
                        onReadOnlyEdit: onReadOnlyEdit
                    )
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(AssetTheme.border.opacity(0.38))
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if !isReadOnly, let onDelete {
                        Button(role: .destructive) {
                            onDelete(item)
                        } label: {
                            Label(AppLocalization.string("删除"), systemImage: "trash")
                        }

                        Button {
                            onEdit(item)
                        } label: {
                            Label(AppLocalization.string("编辑"), systemImage: "pencil")
                        }
                        .tint(AssetTheme.accentBlue)
                    }
                }
            }
        } header: {
            RecordSectionHeader(
                title: category.name,
                amount: categoryTotal.currencyString(),
                amountColor: category.group == .liability ? AssetTheme.negative : AssetTheme.textPrimary,
                accent: accent
            )
            .textCase(nil)
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .listSectionSpacing(8)
    }
}

struct RecordLedgerRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let item: AssetItem
    let snapshotEntry: AssetEntry?
    let accent: Color
    let isHighlighted: Bool
    let onEdit: () -> Void
    let onEditValue: () -> Void
    var isReadOnly: Bool = false
    var onReadOnlyEdit: ((AssetEntry) -> Void)? = nil

    private var resolvedAmount: Double? {
        switch item.valuationMethod {
        case .directAmount:
            return snapshotEntry?.amount
        case .quantityAndUnitPrice:
            guard let quantity = snapshotEntry?.quantity,
                  let unitPrice = snapshotEntry?.unitPrice else {
                return nil
            }
            return quantity * unitPrice
        }
    }

    private var quantityDisplayText: String? {
        guard item.valuationMethod == .quantityAndUnitPrice else { return nil }
        let value = snapshotEntry?.quantity
        let number = value?.plainNumberString() ?? "—"
        guard let unit = item.persistedQuantityUnitTitle, !unit.isEmpty else { return number }
        return "\(number) \(unit)"
    }

    private var hasDisplayValue: Bool {
        switch item.valuationMethod {
        case .directAmount:
            resolvedAmount != nil
        case .quantityAndUnitPrice:
            snapshotEntry?.quantity != nil
        }
    }

    var body: some View {
        (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))) {
            Button(action: handleNameTap) {
                HStack(alignment: .center, spacing: 10) {
                    RecordEntryGlyph(
                        item: item,
                        tint: hasDisplayValue ? accent : AssetTheme.textSecondary,
                        glyphSize: 13
                    )

                    Text(AppLocalization.string(item.name))
                        .font(AppTypography.body)
                        .foregroundStyle(hasDisplayValue ? AssetTheme.textPrimary : AssetTheme.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .layoutPriority(1)

            valueControl
        }
        .padding(.vertical, 4)
        .padding(.horizontal, isHighlighted ? 10 : 0)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(
            isHighlighted ? AssetTheme.gold.opacity(0.10) : Color.clear,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            if isHighlighted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(AssetTheme.gold.opacity(0.42), lineWidth: 1)
            }
        }
    }

    private var valueControl: some View {
        Button(action: handleValueTap) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(resolvedAmount?.currencyString() ?? "—")
                    .font(AppTypography.bodyStrong)
                    .monospacedDigit()
                    .foregroundStyle(item.category?.group == .liability ? AssetTheme.negative : AssetTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)

                if let quantityDisplayText {
                    Text(quantityDisplayText)
                        .font(AppTypography.caption)
                        .monospacedDigit()
                        .foregroundStyle(AssetTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(minWidth: 112, minHeight: 44, alignment: .trailing)
            .financialPrivacy()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func handleNameTap() {
        if isReadOnly, let snapshotEntry {
            onReadOnlyEdit?(snapshotEntry)
        } else {
            onEdit()
        }
    }

    private func handleValueTap() {
        if isReadOnly, let snapshotEntry {
            onReadOnlyEdit?(snapshotEntry)
        } else {
            onEditValue()
        }
    }
}

struct ReorderableRecordCell<Content: View>: View {
    @Environment(\.modelContext) private var modelContext

    let category: AssetCategory
    let item: AssetItem
    @Binding var draggedItemID: UUID?
    var allowsReorder: Bool = true
    @ViewBuilder var content: Content

    init(
        category: AssetCategory,
        item: AssetItem,
        draggedItemID: Binding<UUID?>,
        allowsReorder: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.category = category
        self.item = item
        self._draggedItemID = draggedItemID
        self.allowsReorder = allowsReorder
        self.content = content()
    }

    var body: some View {
        if allowsReorder {
            content
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .opacity(draggedItemID == item.id ? 0.55 : 1)
                .scaleEffect(draggedItemID == item.id ? 0.98 : 1)
                .onDrag {
                    draggedItemID = item.id
                    return NSItemProvider(object: item.id.uuidString as NSString)
                }
                .onDrop(of: [UTType.plainText], delegate: RecordItemDropDelegate(
                    targetItem: item,
                    category: category,
                    draggedItemID: $draggedItemID,
                    modelContext: modelContext
                ))
        } else {
            content
        }
    }
}

struct RecordItemDropDelegate: DropDelegate {
    let targetItem: AssetItem
    let category: AssetCategory
    @Binding var draggedItemID: UUID?
    let modelContext: ModelContext

    func dropEntered(info: DropInfo) {
        guard let draggedItemID,
              draggedItemID != targetItem.id else { return }

        let orderedItems = category.activeSortedItems
        guard let fromIndex = orderedItems.firstIndex(where: { $0.id == draggedItemID }),
              let toIndex = orderedItems.firstIndex(where: { $0.id == targetItem.id }),
              fromIndex != toIndex else { return }

        var reorderedIDs = orderedItems.map(\.id)
        reorderedIDs.move(fromOffsets: IndexSet(integer: fromIndex), toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex)

        withAnimation(.easeInOut(duration: 0.16)) {
            try? AssetItemService.reorderItems(in: category, itemIDsInOrder: reorderedIDs, context: modelContext)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedItemID = nil
        return true
    }

    func dropExited(info: DropInfo) {
    }
}

let assetIconOptions = AssetIconRegistry.definitions

let autoAssetGridColumns = [
    GridItem(.flexible(), spacing: 6),
    GridItem(.flexible(), spacing: 6),
    GridItem(.flexible(), spacing: 6),
    GridItem(.flexible(), spacing: 6)
]

func autoAssetSymbolName(for kind: AutoPricedAssetKind) -> String {
    switch kind {
    case .gold: return "seal.fill"
    case .btc: return "bitcoinsign.circle.fill"
    case .eth: return "e.circle.fill"
    case .bnb: return "b.circle.fill"
    case .sol: return "s.circle.fill"
    case .xrp: return "x.circle.fill"
    case .doge: return "d.circle.fill"
    case .usd: return "dollarsign.circle.fill"
    case .eur: return "eurosign.circle.fill"
    case .gbp: return "sterlingsign.circle.fill"
    case .jpy: return "yensign.circle.fill"
    case .hkd: return "dollarsign.circle.fill"
    case .sgd: return "dollarsign.circle.fill"
    case .aud: return "dollarsign.circle.fill"
    case .cad: return "dollarsign.circle.fill"
    case .krw: return "wonsign.circle.fill"
    }
}

