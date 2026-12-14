import AssetTimeMachineBacktestCore
import SwiftUI
import UIKit
import UserNotifications

struct SettingsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var appLanguageStore: AppLanguageStore
    @AppStorage(AssetChangePreferences.key, store: AssetChangePreferences.defaults) private var assetChangeColorRaw = AssetChangeColorScheme.region.rawValue
    @AppStorage(AppAppearanceMode.defaultsKey) private var appearanceModeRawValue: String = AppAppearanceMode.system.rawValue
    @AppStorage(MonthlyExpenseEstimateStorage.defaultsKey) private var storedMonthlyExpenseEstimate = ""
    @AppStorage("dashboard.monthlyExpense") private var dashboardMonthlyExpense: Double = 3000
    @AppStorage("app.notifications.enabled") private var notificationEnabled = false
    @AppStorage("app.notifications.intervalHours") private var notificationIntervalHours: Double = 1
    @AppStorage("app.strategyNotifications.enabled") private var strategyNotificationEnabled = false
    @AppStorage("app.strategyNotifications.templateID") private var strategyNotificationTemplateID = StrategyRebalanceDefaults.defaultTemplateID
    @AppStorage("app.strategyNotifications.hour") private var strategyNotificationHour: Int = StrategyNotificationDefaults.defaultHour
    @AppStorage("dashboard.amountsVisible", store: AppPrivacyPreferences.defaults) private var amountsVisible = true
    @AppStorage("app.privacy.protectAppSwitcher", store: AppPrivacyPreferences.defaults) private var protectsAppSwitcher = true
    @AppStorage("app.notifications.includesAmounts", store: AppPrivacyPreferences.defaults) private var notificationIncludesAmounts = false
    @ObservedObject var cloudStore: AssetTimeMachineCloudStore
    let isActive: Bool
    let onSendStrategyTestNotification: () async -> StrategyTestNotificationResult
    let onReplayOnboarding: () -> Void

    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var showsLogoutConfirmation = false
    @State private var showsCloudSyncModal = false
    @State private var showsAccountDeletion = false
    @State private var isSendingStrategyTestNotification = false
    @State private var strategyTestNotificationMessage: String?
    @State private var showsLanguageSelection = false
    @State private var showsStrategyLibrary = false
    @State private var showsMonthlyExpenseEstimator = false
    @State private var showsLocalRecordsTransfer = false
    @State private var showsSupport = false
    @State private var pendingAppLanguage: AppLanguage?
    #if DEBUG
    @State private var didOpenPreviewSheet = false
    #endif

    init(
        cloudStore: AssetTimeMachineCloudStore,
        isActive: Bool,
        onSendStrategyTestNotification: @escaping () async -> StrategyTestNotificationResult,
        onReplayOnboarding: @escaping () -> Void
    ) {
        self.cloudStore = cloudStore
        self.isActive = isActive
        self.onSendStrategyTestNotification = onSendStrategyTestNotification
        self.onReplayOnboarding = onReplayOnboarding
    }

    private var selectedStrategyTemplate: AdvancedBacktestStrategyTemplate? {
        StrategyRebalanceDefaults.template(for: strategyNotificationTemplateID)
    }

    private var canLogout: Bool {
        cloudStore.currentUser != nil || cloudStore.hasToken
    }

    private var currentAppearanceMode: AppAppearanceMode {
        AppAppearanceMode(rawValue: appearanceModeRawValue) ?? .system
    }

    private var currentAppLanguage: AppLanguage {
        appLanguageStore.language
    }

    private var cloudOverviewKey: String {
        SettingsOverviewStatus.cloudKey(
            hasAccount: canLogout,
            isWorking: cloudStore.isWorking || cloudStore.isSessionPending,
            completedInitialSync: cloudStore.hasCompletedInitialSync,
            hasError: !(cloudStore.errorMessage?.isEmpty ?? true)
        )
    }

    private var notificationOverviewKey: String {
        SettingsOverviewStatus.notificationKey(
            assetBriefingEnabled: notificationEnabled,
            rebalanceReminderEnabled: strategyNotificationEnabled,
            authorizationDenied: notificationStatus == .denied
        )
    }

    private var cloudOverviewColor: Color {
        switch cloudStore.indicatorState {
        case .healthy:
            return AssetTheme.positive
        case .warning:
            return AssetTheme.negative
        case .idle, .checking:
            return AssetTheme.gold
        }
    }

    private var notificationOverviewColor: Color {
        if notificationStatus == .denied {
            return AssetTheme.negative
        }
        return notificationEnabled || strategyNotificationEnabled ? AssetTheme.gold : AssetTheme.textSecondary
    }

    private var cloudAccountSubtitle: String? {
        if let currentUser = cloudStore.currentUser {
            return currentUser.displayName
        }
        if cloudStore.isSessionPending {
            return AppLocalization.string("正在恢复登录")
        }
        return nil
    }

    private var appVersionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String

        switch (version, build) {
        case let (.some(version), .some(build)) where !version.isEmpty && !build.isEmpty:
            return "\(version) (\(build))"
        case let (.some(version), _) where !version.isEmpty:
            return version
        case let (_, .some(build)) where !build.isEmpty:
            return build
        default:
            return AppLocalization.string("未知版本")
        }
    }

    private var appStoreReviewURL: URL? {
        URL(string: "itms-apps://itunes.apple.com/app/id6764277773?action=write-review")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AssetTheme.background.ignoresSafeArea()

                #if targetEnvironment(macCatalyst)
                List {
                    pageOverviewSection
                    preferencesSection
                    planningSection
                    automationSection
                    dataSection
                    supportSection
                }
                .id(appLanguageStore.language.rawValue)
                .listStyle(.plain)
                .listSectionSpacing(.custom(settingsSectionSpacing))
                .scrollContentBackground(.hidden)
                .contentMargins(.top, 0, for: .scrollContent)
                .contentMargins(.bottom, settingsBottomMargin, for: .scrollContent)
                .environment(\.defaultMinListRowHeight, settingsRowHeight)
                #else
                ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        SettingsLedgerHeader()
                        planningSection
                        preferencesSection.id("preferences")
                        automationSection.id("automation")
                        dataSection.id("data")
                        supportSection.id("support")
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
                .id(appLanguageStore.language.rawValue)
                .clipped()
                #if DEBUG
                .task {
                    let args = ProcessInfo.processInfo.arguments
                    if let i = args.firstIndex(of: "-previewSettingsAnchor"), args.indices.contains(i + 1) {
                        try? await Task.sleep(for: .milliseconds(300))
                        proxy.scrollTo(args[i + 1], anchor: .top)
                    }
                }
                #endif
                }
                #endif
            }
            .toolbar(.hidden, for: .navigationBar)
            .task(id: isActive) {
                guard isActive else { return }
                normalizeStrategyNotificationTemplateIfNeeded()
                await reloadNotificationStatus()
                #if DEBUG
                presentPreviewSheetIfRequested()
                #endif
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active, isActive else { return }
                Task { await reloadNotificationStatus() }
            }
            .onChange(of: notificationEnabled) { _, _ in
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    await reloadNotificationStatus()
                }
            }
            .onChange(of: strategyNotificationEnabled) { _, _ in
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    await reloadNotificationStatus()
                }
            }
            .sheet(isPresented: $showsLanguageSelection, onDismiss: applyPendingAppLanguage) {
                AppLanguageSelectionSheet(currentLanguage: currentAppLanguage) { language in
                    pendingAppLanguage = language
                    showsLanguageSelection = false
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showsCloudSyncModal) {
                NavigationStack {
                    AssetTimeMachineCloudPage(store: cloudStore)
                }
                #if targetEnvironment(macCatalyst)
                .frame(width: 470, height: cloudStore.currentUser == nil ? 230 : 400)
                .presentationSizing(.fitted)
                #else
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                #endif
            }
            .sheet(isPresented: $showsAccountDeletion) {
                CloudAccountDeletionView(store: cloudStore) { showsAccountDeletion = false }
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showsStrategyLibrary) {
                AdvancedStrategyLibrarySheet(
                    templates: StrategyRebalanceDefaults.eligibleTemplates,
                    activeTemplateID: selectedStrategyTemplate?.id,
                    titleLocalizationKey: "选择调仓策略"
                ) { template in
                    strategyNotificationTemplateID = template.id
                    showsStrategyLibrary = false
                }
                .presentationDetents([.fraction(0.72), .large])
                .presentationDragIndicator(.visible)
            }
            .navigationDestination(isPresented: $showsMonthlyExpenseEstimator) {
                MonthlyExpenseEstimatorView(cloudStore: cloudStore)
            }
            .navigationDestination(isPresented: $showsLocalRecordsTransfer) {
                LocalRecordsTransferView(cloudStore: cloudStore)
            }
            .navigationDestination(isPresented: $showsSupport) { AppSupportView() }
            .alert(AppLocalization.string("退出云同步"), isPresented: $showsLogoutConfirmation) {
                Button(AppLocalization.string("取消"), role: .cancel) {}
                Button(AppLocalization.string("退出"), role: .destructive) {
                    cloudStore.logout()
                }
            }
        }
    }

    #if DEBUG
    /// Navigation only, for isolated simulator captures; uses the real views and state.
    private func presentPreviewSheetIfRequested() {
        guard !didOpenPreviewSheet else { return }
        let arguments = ProcessInfo.processInfo.arguments
        var destination: String?
        if let index = arguments.firstIndex(of: "-previewSettingsSheet"), arguments.indices.contains(index + 1) {
            destination = arguments[index + 1]
        } else if AppPreviewSession.isActive && arguments.contains("-macPreviewCloud") {
            destination = "cloud"
        }
        guard let destination else { return }
        didOpenPreviewSheet = true
        switch destination {
        case "cloud": showsCloudSyncModal = true
        case "language": showsLanguageSelection = true
        case "expenses": showsMonthlyExpenseEstimator = true
        case "transfer": showsLocalRecordsTransfer = true
        case "support": showsSupport = true
        default: break
        }
    }
    #endif

    private var settingsSectionSpacing: CGFloat {
        #if targetEnvironment(macCatalyst)
        8
        #else
        18
        #endif
    }

    private var settingsBottomMargin: CGFloat {
        #if targetEnvironment(macCatalyst)
        24
        #else
        88
        #endif
    }

    private var settingsRowHeight: CGFloat {
        #if targetEnvironment(macCatalyst)
        46
        #else
        58
        #endif
    }

    private var pageOverviewSection: some View {
        Section {
            SettingsPageHeader()
            .settingsHeaderRow()

            SettingsOverviewRail(
                cloudValue: AppLocalization.string(cloudOverviewKey),
                cloudColor: cloudOverviewColor,
                notificationValue: AppLocalization.string(notificationOverviewKey),
                notificationColor: notificationOverviewColor,
                onOpenCloud: { showsCloudSyncModal = true }
            )
            .settingsHeaderRow()
        }
    }

    private var preferencesSection: some View {
        Section {
            #if targetEnvironment(macCatalyst)
            HStack(spacing: 12) {
                SettingsRowLabel(
                    title: AppLocalization.string("外观"),
                    systemImage: "circle.lefthalf.filled"
                )
                Spacer(minLength: 10)
                Picker(AppLocalization.string("外观"), selection: $appearanceModeRawValue) {
                    ForEach(AppAppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            .frame(minHeight: 46)
            .settingsSurfaceRow()
            #else
            SettingsLedgerAppearancePicker(selection: $appearanceModeRawValue)
            .settingsSurfaceRow()
            #endif

            (dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 12))) {
                SettingsRowLabel(title: AppLocalization.string("涨跌配色"), systemImage: "paintpalette")
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                Picker(AppLocalization.string("涨跌配色"), selection: $assetChangeColorRaw) {
                    ForEach(AssetChangeColorScheme.allCases) { scheme in
                        Text(scheme.title).tag(scheme.rawValue)
                    }
                }
                .labelsHidden()
                .tint(AssetTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .settingsSurfaceRow()
            Button {
                pendingAppLanguage = nil
                showsLanguageSelection = true
            } label: {
                SettingsNavigationRow(
                    title: AppLocalization.string("语言"),
                    systemImage: "globe",
                    value: currentAppLanguage.title
                )
            }
            .buttonStyle(SettingsLedgerButtonStyle())
            .foregroundStyle(AssetTheme.textPrimary)
            .settingsSurfaceRow()

            Button(action: onReplayOnboarding) {
                SettingsNavigationRow(
                    title: AppLocalization.string("新手引导"),
                    systemImage: "book.closed"
                )
            }
            .buttonStyle(SettingsLedgerButtonStyle())
            .settingsSurfaceRow()

            Toggle(AppLocalization.string("隐藏资产金额"), isOn: Binding(get: { !amountsVisible }, set: { amountsVisible = !$0 }))
                .tint(AssetTheme.gold).settingsSurfaceRow()
            Toggle(AppLocalization.string("后台预览保护"), isOn: $protectsAppSwitcher)
                .tint(AssetTheme.gold).settingsSurfaceRow()
        } header: {
            SettingsSectionHeader(title: AppLocalization.string("偏好"))
        }
    }

    private var automationSection: some View {
        Section {
            HStack(spacing: 12) {
                SettingsRowLabel(
                    title: AppLocalization.string("资产播报"),
                    systemImage: "megaphone",
                    subtitle: notificationEnabled ? intervalLabel(notificationIntervalHours) : nil
                )

                Spacer(minLength: 8)

                Toggle("", isOn: $notificationEnabled)
                    .labelsHidden()
                    .tint(AssetTheme.gold)
                    .accessibilityLabel(AppLocalization.string("资产播报"))

                Menu {
                    Picker(AppLocalization.string("播报频率"), selection: $notificationIntervalHours) {
                        ForEach(AssetNotificationService.intervalOptions, id: \.self) { hours in
                            Text(intervalLabel(hours)).tag(hours)
                        }
                    }
                } label: {
                    SettingsDisclosureIcon(isInteractive: true)
                        .accessibilityLabel(AppLocalization.string("播报频率"))
                        .accessibilityValue(intervalLabel(notificationIntervalHours))
                }
            }
            .settingsSurfaceRow()

            HStack(spacing: 12) {
                SettingsRowLabel(
                    title: AppLocalization.string("每日调仓提醒"),
                    systemImage: "clock",
                    subtitle: strategyNotificationEnabled ? strategyHourLabel(strategyNotificationHour) : nil
                )

                Spacer(minLength: 8)

                Toggle("", isOn: $strategyNotificationEnabled)
                    .labelsHidden()
                    .tint(AssetTheme.gold)
                    .disabled(StrategyRebalanceDefaults.eligibleTemplates.isEmpty)
                    .accessibilityLabel(AppLocalization.string("每日调仓提醒"))

                Menu {
                    Picker(AppLocalization.string("提醒时间"), selection: $strategyNotificationHour) {
                        ForEach(AssetNotificationService.strategyHourOptions, id: \.self) { hour in
                            Text(strategyHourLabel(hour)).tag(hour)
                        }
                    }
                } label: {
                    SettingsDisclosureIcon(isInteractive: true)
                        .accessibilityLabel(AppLocalization.string("提醒时间"))
                        .accessibilityValue(strategyHourLabel(strategyNotificationHour))
                }
            }
            .settingsSurfaceRow()

            Button {
                showsStrategyLibrary = true
            } label: {
                SettingsStrategySummaryRow(template: selectedStrategyTemplate)
            }
            .buttonStyle(SettingsLedgerButtonStyle())
            .disabled(StrategyRebalanceDefaults.eligibleTemplates.isEmpty)
            .accessibilityLabel(AppLocalization.string("调仓策略"))
            .accessibilityValue(selectedStrategyTemplate.map(StrategyRebalanceDefaults.pickerTitle)
                ?? AppLocalization.string("未选择策略"))
            .settingsSurfaceRow()

            if !StrategyRebalanceDefaults.eligibleTemplates.isEmpty {
                Toggle(AppLocalization.string("测试通知包含金额"), isOn: $notificationIncludesAmounts)
                    .disabled(!amountsVisible)
                    .tint(AssetTheme.gold).settingsSurfaceRow()
                Button {
                    sendStrategyTestNotification()
                } label: {
                    SettingsNavigationRow(
                        title: AppLocalization.string("发送测试提醒"),
                        systemImage: "paperplane",
                        showsChevron: false,
                        isLoading: isSendingStrategyTestNotification
                    )
                }
                .buttonStyle(SettingsLedgerButtonStyle())
                .disabled(isSendingStrategyTestNotification)
                .settingsSurfaceRow()
            }

            if notificationStatus == .denied {
                Button {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    openURL(url)
                } label: {
                    SettingsNavigationRow(
                        title: AppLocalization.string("打开系统通知设置"),
                        systemImage: "gearshape",
                        trailingSystemImage: "arrow.up.right.square"
                    )
                }
                .buttonStyle(SettingsLedgerButtonStyle())
                .settingsSurfaceRow()
            }

            if let strategyTestNotificationMessage {
                SettingsInlineMessage(text: strategyTestNotificationMessage)
                    .settingsSurfaceRow()
            }
        } header: {
            SettingsSectionHeader(title: AppLocalization.string("自动化"))
        }
    }

    private var planningSection: some View {
        Section {
            Button {
                showsMonthlyExpenseEstimator = true
            } label: {
                #if targetEnvironment(macCatalyst)
                SettingsNavigationRow(
                    title: AppLocalization.string("月开支估算"),
                    systemImage: "calculator",
                    value: MonthlyExpenseEstimateStorage.monthlyAverage(
                        from: storedMonthlyExpenseEstimate,
                        fallback: dashboardMonthlyExpense
                    ).currencyString()
                )
                #else
                SettingsLedgerExpenseRow(
                    value: MonthlyExpenseEstimateStorage.monthlyAverage(
                        from: storedMonthlyExpenseEstimate,
                        fallback: dashboardMonthlyExpense
                    ).currencyString()
                )
                #endif
            }
            .buttonStyle(SettingsLedgerButtonStyle())
            .settingsSurfaceRow()
        } header: {
            SettingsSectionHeader(title: AppLocalization.string("规划"))
        }
    }

    private var dataSection: some View {
        Section {
            Button { showsLocalRecordsTransfer = true } label: {
                SettingsNavigationRow(
                    title: AppLocalization.string("本机备份与恢复"),
                    systemImage: "externaldrive"
                )
            }
            .buttonStyle(SettingsLedgerButtonStyle())
            .settingsSurfaceRow()

            Button {
                showsCloudSyncModal = true
            } label: {
                SettingsNavigationRow(
                    title: AppLocalization.string("云同步"),
                    systemImage: "icloud",
                    subtitle: cloudAccountSubtitle,
                    value: AppLocalization.string(cloudOverviewKey)
                )
            }
            .buttonStyle(SettingsLedgerButtonStyle())
            .settingsSurfaceRow()

            if canLogout {
                Button(role: .destructive) {
                    showsLogoutConfirmation = true
                } label: {
                    SettingsNavigationRow(
                        title: AppLocalization.string("退出云同步"),
                        systemImage: "rectangle.portrait.and.arrow.right",
                        tint: AssetTheme.negative,
                        showsChevron: false
                    )
                }
                .foregroundStyle(AssetTheme.negative)
                .disabled(cloudStore.isWorking)
                .settingsSurfaceRow()
                Button(role: .destructive) {
                    showsAccountDeletion = true
                } label: {
                    SettingsNavigationRow(
                        title: AppLocalization.string("删除账户"),
                        systemImage: "person.crop.circle.badge.minus",
                        tint: AssetTheme.negative
                    )
                }
                .buttonStyle(SettingsLedgerButtonStyle())
                .disabled(cloudStore.isWorking)
                .settingsSurfaceRow()
            }
        } header: {
            SettingsSectionHeader(title: AppLocalization.string("数据"))
        }
    }

    private var supportSection: some View {
        Section {
            Button { showsSupport = true } label: {
                SettingsNavigationRow(title: AppLocalization.string("帮助与反馈"), systemImage: "questionmark.circle")
            }
            .buttonStyle(SettingsLedgerButtonStyle()).settingsSurfaceRow()

            Link(destination: AppSupport.privacy) {
                SettingsNavigationRow(title: AppLocalization.string("隐私政策"), systemImage: "hand.raised",
                    trailingSystemImage: "arrow.up.right.square")
            }.settingsSurfaceRow()

            Button {
                guard let appStoreReviewURL else { return }
                openURL(appStoreReviewURL)
            } label: {
                SettingsNavigationRow(
                    title: AppLocalization.string("在 App Store 评分"),
                    systemImage: "star",
                    trailingSystemImage: "arrow.up.right.square"
                )
            }
            .buttonStyle(SettingsLedgerButtonStyle())
            .settingsSurfaceRow()

            SettingsNavigationRow(
                title: AppLocalization.string("版本"),
                systemImage: "info.circle",
                value: appVersionText,
                showsChevron: false
            )
            .settingsSurfaceRow()
        } header: {
            SettingsSectionHeader(title: AppLocalization.string("支持"))
        }
    }

    @MainActor
    private func applyPendingAppLanguage() {
        guard let pendingAppLanguage else { return }
        self.pendingAppLanguage = nil
        guard pendingAppLanguage != appLanguageStore.language else { return }
        appLanguageStore.select(pendingAppLanguage)
    }

    private func intervalLabel(_ hours: Double) -> String {
        let integer = Int(hours)
        if integer == 24 {
            return AppLocalization.string("每天一次")
        }
        return AppLocalization.format("每 %d 小时", integer)
    }

    private func strategyHourLabel(_ hour: Int) -> String {
        AppLocalization.format("%02d:00", min(max(hour, 0), 23))
    }

    private func normalizeStrategyNotificationTemplateIfNeeded() {
        guard StrategyRebalanceDefaults.template(for: strategyNotificationTemplateID)?.id != strategyNotificationTemplateID else { return }
        strategyNotificationTemplateID = StrategyRebalanceDefaults.defaultTemplateID
    }

    private func sendStrategyTestNotification() {
        guard !isSendingStrategyTestNotification else { return }
        isSendingStrategyTestNotification = true
        strategyTestNotificationMessage = nil

        Task {
            let result = await onSendStrategyTestNotification()
            await reloadNotificationStatus()
            isSendingStrategyTestNotification = false
            switch result {
            case .sent:
                strategyTestNotificationMessage = AppLocalization.string("测试提醒已发送")
            case .denied:
                strategyTestNotificationMessage = AppLocalization.string("通知权限未开启")
            case .failed(let message):
                strategyTestNotificationMessage = "\(AppLocalization.string("发送测试提醒"))：\(message)"
            }
        }
    }

    private func reloadNotificationStatus() async {
        notificationStatus = await AssetNotificationService.authorizationStatus()
    }
}

private struct SettingsPageHeader: View {
    var body: some View {
        Text(AppLocalization.string("设置"))
            #if targetEnvironment(macCatalyst)
            .font(.system(size: 25, weight: .semibold))
            #else
            .font(.largeTitle.weight(.semibold))
            #endif
            .foregroundStyle(AssetTheme.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, headerTopPadding)
            .padding(.bottom, headerBottomPadding)
    }

    private var headerTopPadding: CGFloat {
        #if targetEnvironment(macCatalyst)
        8
        #else
        16
        #endif
    }

    private var headerBottomPadding: CGFloat {
        #if targetEnvironment(macCatalyst)
        4
        #else
        8
        #endif
    }
}

private struct SettingsOverviewRail: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let cloudValue: String
    let cloudColor: Color
    let notificationValue: String
    let notificationColor: Color
    let onOpenCloud: () -> Void

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 0) {
                    cloudItem
                    SettingsOverviewHorizontalDivider()
                    notificationItem
                }
            } else {
                HStack(spacing: 0) {
                    cloudItem
                    SettingsOverviewDivider()
                    notificationItem
                }
            }
        }
        .padding(.vertical, verticalPadding)
        .overlay(alignment: .top) {
            Rectangle().fill(AssetTheme.border.opacity(0.78)).frame(height: 0.5)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(AssetTheme.border.opacity(0.78)).frame(height: 0.5)
        }
    }

    private var verticalPadding: CGFloat {
        #if targetEnvironment(macCatalyst)
        8
        #else
        14
        #endif
    }

    private var cloudItem: some View {
        Button(action: onOpenCloud) {
            SettingsOverviewItem(
                title: AppLocalization.string("云同步"),
                value: cloudValue,
                systemImage: "icloud",
                tint: cloudColor,
                accessorySystemImage: "chevron.right"
            )
        }
        .buttonStyle(SettingsLedgerButtonStyle())
    }

    private var notificationItem: some View {
        SettingsOverviewItem(
            title: AppLocalization.string("通知"),
            value: notificationValue,
            systemImage: "bell",
            tint: notificationColor
        )
    }
}

private struct SettingsOverviewItem: View {
    let title: String
    let value: String
    let systemImage: String
    let tint: Color
    var accessorySystemImage: String? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(AssetTheme.textPrimary)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(AssetTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(value)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let accessorySystemImage {
                Spacer(minLength: 4)
                Image(systemName: accessorySystemImage)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(AssetTheme.textSecondary.opacity(0.72))
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 44, alignment: .center)
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct SettingsOverviewDivider: View {
    var body: some View {
        Rectangle()
            .fill(AssetTheme.border.opacity(0.8))
            .frame(width: 0.5, height: 44)
    }
}

private struct SettingsOverviewHorizontalDivider: View {
    var body: some View {
        Rectangle()
            .fill(AssetTheme.border.opacity(0.8))
            .frame(height: 0.5)
            .padding(.horizontal, 6)
    }
}

private struct SettingsSectionHeader: View {
    let title: String

    var body: some View {
        #if targetEnvironment(macCatalyst)
        Text(title)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(AssetTheme.textSecondary)
            .textCase(nil)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.bottom, 5)
            .listRowInsets(EdgeInsets())
        #else
        Text(title)
            .font(AppTypography.meta)
            .foregroundStyle(AssetTheme.goldSoft)
            .textCase(nil)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 20)
            .padding(.bottom, 8)
            .overlay(alignment: .bottom) { SettingsLedgerRule() }
            .accessibilityAddTraits(.isHeader)
        #endif
    }
}

private struct SettingsNavigationRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title: String
    let systemImage: String
    var subtitle: String? = nil
    var value: String? = nil
    var tint: Color = AssetTheme.textPrimary
    var showsChevron = true
    var trailingSystemImage: String? = nil
    var isLoading = false

    var body: some View {
        HStack(spacing: 12) {
            SettingsRowLabel(
                title: title,
                systemImage: systemImage,
                tint: tint,
                subtitle: subtitle,
                detail: dynamicTypeSize.isAccessibilitySize ? value : nil
            )
            .layoutPriority(1)

            Spacer(minLength: 10)

            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .tint(AssetTheme.gold)
            } else if let value, !dynamicTypeSize.isAccessibilitySize {
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(AssetTheme.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }

            if let trailingSystemImage {
                Image(systemName: trailingSystemImage)
                    .font(AppTypography.metaStrong)
                    .foregroundStyle(AssetTheme.textSecondary)
            } else if showsChevron {
                SettingsDisclosureIcon()
            }
        }
        .frame(minHeight: rowHeight)
        .contentShape(Rectangle())
    }

    private var rowHeight: CGFloat {
        #if targetEnvironment(macCatalyst)
        46
        #else
        46
        #endif
    }
}

private struct SettingsStrategySummaryRow: View {
    let template: AdvancedBacktestStrategyTemplate?

    var body: some View {
        HStack(spacing: 12) {
            #if targetEnvironment(macCatalyst)
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(AssetTheme.textPrimary)
                .frame(width: 24)
            #endif

            VStack(alignment: .leading, spacing: 3) {
                #if targetEnvironment(macCatalyst)
                Text(AppLocalization.string("当前策略"))
                    .font(.body.weight(.medium))
                    .foregroundStyle(AssetTheme.textPrimary)
                #else
                Text(AppLocalization.string("调仓策略"))
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(AssetTheme.textPrimary)
                #endif

                HStack(spacing: 6) {
                    Text(template?.title ?? AppLocalization.string("暂无策略"))
                        .font(.subheadline)
                        .foregroundStyle(AssetTheme.textSecondary)
                        .lineLimit(2)

                    if let template,
                       BacktestProductStrategyCatalog.isAdviceEligibleTemplateID(template.id) {
                        CuratedStrategyBadge(compact: true)
                    }
                }
            }

            Spacer(minLength: 8)
            SettingsDisclosureIcon()
        }
        .frame(minHeight: 68)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct SettingsRowLabel: View {
    let title: String
    let systemImage: String
    var tint: Color = AssetTheme.textPrimary
    var subtitle: String? = nil
    var detail: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            #if targetEnvironment(macCatalyst)
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 24)
            #endif

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    #if targetEnvironment(macCatalyst)
                    .font(.body.weight(.medium))
                    #else
                    .font(AppTypography.rowTitle)
                    #endif
                    .foregroundStyle(tint)
                    .lineLimit(2)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(AssetTheme.textSecondary)
                        .lineLimit(2)
                }

                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(AssetTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 6)
        }
    }
}

private struct SettingsDisclosureIcon: View {
    var isInteractive = false

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(AssetTheme.textSecondary)
            .frame(width: isInteractive ? 44 : 12, height: 44, alignment: .trailing)
            .contentShape(Rectangle())
    }
}

private struct SettingsInlineMessage: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "info.circle")
                .font(AppTypography.metaStrong)
                .foregroundStyle(AssetTheme.gold)

            Text(text)
                .font(AppTypography.caption)
                .foregroundStyle(AssetTheme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12)
    }
}

private extension View {
    func settingsHeaderRow() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: 22, bottom: 0, trailing: 22))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    func settingsSurfaceRow() -> some View {
        #if targetEnvironment(macCatalyst)
        listRowInsets(EdgeInsets(top: 0, leading: 22, bottom: 0, trailing: 22))
            .listRowBackground(AssetTheme.surface.opacity(0.48))
            .listRowSeparatorTint(AssetTheme.border.opacity(0.82))
            .alignmentGuide(.listRowSeparatorLeading) { _ in 36 }
        #else
        frame(minHeight: 46)
            .overlay(alignment: .bottom) { SettingsLedgerRule() }
        #endif
    }
}

private struct AppLanguageSelectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let currentLanguage: AppLanguage
    let onSelect: (AppLanguage) -> Void

    var body: some View {
        NavigationStack {
            List(AppLanguage.allCases) { language in
                Button {
                    onSelect(language)
                } label: {
                    HStack(spacing: 12) {
                        Text(language.title)
                            .foregroundStyle(AssetTheme.textPrimary)

                        Spacer()

                        if language == currentLanguage {
                            Image(systemName: "checkmark")
                                .font(AppTypography.captionStrong)
                                .foregroundStyle(AssetTheme.gold)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(SettingsLedgerButtonStyle())
                .listRowBackground(AssetTheme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(AssetTheme.background)
            .navigationTitle(AppLocalization.string("语言"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("完成")) { dismiss() }
                        .tint(AssetTheme.gold)
                }
            }
        }
    }
}

struct SnapshotCategoryItems: Identifiable {
    let category: AssetCategory
    let items: [AssetItem]

    var id: UUID { category.id }
}
