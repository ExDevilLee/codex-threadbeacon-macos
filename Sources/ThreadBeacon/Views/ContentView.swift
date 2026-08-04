import AppKit
import ThreadBeaconCore
import SwiftUI

struct ContentView: View {
    @ObservedObject var store: ThreadStatusStore
    @ObservedObject var codexUsageStore: CodexUsageStore
    @ObservedObject var updateCheckStore: UpdateCheckStore
    @ObservedObject var accessibilityPermissionStore: AccessibilityPermissionStore
    @ObservedObject var resetSignalStore: ResetSignalStore
    @Environment(\.locale) private var locale
    @AppStorage("windowPinned") private var isWindowPinned = false
    @AppStorage(DisplayPreferenceKeys.refreshIntervalSeconds)
    private var refreshIntervalSeconds = DisplaySettings.defaultRefreshIntervalSeconds
    @AppStorage(DisplayPreferenceKeys.maximumTaskCount)
    private var maximumTaskCount = DisplaySettings.defaultMaximumTaskCount
    @AppStorage(DisplayPreferenceKeys.justCompletedRetentionMinutes)
    private var justCompletedRetentionMinutes = DisplaySettings.defaultJustCompletedRetentionMinutes
    @AppStorage(DisplayPreferenceKeys.colorBlindSafeStatusIndicators)
    private var usesColorBlindSafeStatusIndicators = DisplaySettings.defaultColorBlindSafeStatusIndicators
    @State private var monitoringMode = MonitoringMode.active
    @State private var isShowingIgnoredTasks = false
    @State private var pendingArchiveRestore: ThreadSnapshot?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .background {
            ZStack {
                WindowLevelBridge(mode: WindowPinMode(isPinned: isWindowPinned))
                WindowPlacementBridge()
            }
                .frame(width: 0, height: 0)
        }
        .task(id: monitoringSchedule) {
            guard monitoringSchedule.mode.shouldAutoRefresh else { return }
            await store.refresh(notificationPolicy: .baseline)
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(monitoringSchedule.refreshIntervalSeconds))
                } catch {
                    return
                }
                await store.refresh(notificationPolicy: .notify)
            }
        }
        .task {
            do {
                try await Task.sleep(for: .seconds(5))
            } catch {
                return
            }
            await updateCheckStore.checkAutomatically()
        }
        .task {
            await codexUsageStore.refresh()
            resetSignalStore.observeUsage(codexUsageStore.snapshot)
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(60))
                } catch {
                    return
                }
                await codexUsageStore.refresh()
                resetSignalStore.observeUsage(codexUsageStore.snapshot)
            }
        }
        .task {
            await resetSignalStore.refreshForecast()
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(900))
                } catch {
                    return
                }
                await resetSignalStore.refreshForecast()
            }
        }
        .onChange(of: maximumTaskCount) { _, newValue in
            let settings = DisplaySettings(
                refreshIntervalSeconds: refreshIntervalSeconds,
                maximumTaskCount: newValue
            )
            store.updateVisibleLimit(settings.maximumTaskCount)
            Task { await store.refresh(notificationPolicy: .baseline) }
        }
        .onChange(of: justCompletedRetentionMinutes) { _, newValue in
            let settings = DisplaySettings(
                refreshIntervalSeconds: refreshIntervalSeconds,
                maximumTaskCount: maximumTaskCount,
                justCompletedRetentionMinutes: newValue
            )
            store.updateJustCompletedRetention(
                minutes: settings.justCompletedRetentionMinutes
            )
            Task { await store.refresh(notificationPolicy: .baseline) }
        }
        .confirmationDialog(
            "恢复为激活状态？",
            isPresented: archiveRestoreConfirmationIsPresented,
            titleVisibility: .visible,
            presenting: pendingArchiveRestore
        ) { snapshot in
            Button("恢复") {
                pendingArchiveRestore = nil
                Task { await store.restoreArchivedFavorite(snapshot.id) }
            }
            Button("取消", role: .cancel) {
                pendingArchiveRestore = nil
            }
        } message: { snapshot in
            Text(AppLocalization.formatted(
                "将调用本机 Codex CLI 恢复“%@”。恢复后继续保留收藏；旧会话可能不会重新出现在 Codex App 侧边栏。",
                locale: locale,
                snapshot.title.isEmpty ? localized("未命名任务") : snapshot.title
            ))
        }
        .alert(
            archiveRestoreFeedbackTitle,
            isPresented: archiveRestoreFeedbackIsPresented
        ) {
            Button("好") {
                store.dismissArchiveRestoreFeedback()
            }
        } message: {
            Text(archiveRestoreFeedbackMessage)
        }
        .alert(
            localized("无法打开 Codex 任务"),
            isPresented: taskOpenFailureIsPresented
        ) {
            if accessibilityPermissionStore.taskOpenResult?
                .shouldOfferAccessibilitySettings == true {
                Button("打开辅助功能设置") {
                    accessibilityPermissionStore.openSystemSettings()
                    accessibilityPermissionStore.dismissTaskOpenResult()
                }
            }
            Button("好") {
                accessibilityPermissionStore.dismissTaskOpenResult()
            }
        } message: {
            Text(taskOpenFailureMessage)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Codex 任务")
                .font(.headline)
            Text(taskCountLabel.displayText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .help(taskCountLabel.explanation)
                .accessibilityLabel(taskCountLabel.explanation)

            Spacer(minLength: 8)

            Button {
                store.toggleFavoritesOnly()
                Task { await store.refresh(notificationPolicy: .baseline) }
            } label: {
                Image(systemName: store.showsFavoritesOnly ? "star.fill" : "star")
                    .foregroundStyle(store.showsFavoritesOnly ? Color.accentColor : Color.secondary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .help(localized(store.showsFavoritesOnly ? "显示全部任务" : "仅显示收藏"))
            .accessibilityLabel(localized(store.showsFavoritesOnly ? "显示全部任务" : "仅显示收藏"))

            Button {
                isWindowPinned.toggle()
            } label: {
                Image(systemName: isWindowPinned ? "pin.fill" : "pin")
                    .foregroundStyle(isWindowPinned ? Color.accentColor : Color.secondary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .help(localized(isWindowPinned ? "取消钉住" : "钉在最前面"))
            .accessibilityLabel(localized(isWindowPinned ? "取消钉住" : "钉在最前面"))

            if !store.ignoredThreadIDs.isEmpty {
                Button {
                    isShowingIgnoredTasks.toggle()
                } label: {
                    Image(systemName: "eye.slash")
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .help("管理已忽略任务")
                .accessibilityLabel(AppLocalization.formatted(
                    "管理已忽略任务，共 %lld 个",
                    locale: locale,
                    store.ignoredThreadIDs.count
                ))
                .popover(isPresented: $isShowingIgnoredTasks) {
                    IgnoredThreadsView(store: store)
                        .environment(\.locale, locale)
                }
            }

            SettingsLink {
                Image(systemName: "gearshape")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .help("设置")
            .accessibilityLabel("打开设置")

            Button {
                monitoringMode.toggle()
            } label: {
                Image(systemName: monitoringMode == .active ? "pause.fill" : "play.fill")
                    .foregroundStyle(monitoringMode == .paused ? Color.accentColor : Color.secondary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .help(localized(monitoringMode == .active ? "暂停监听" : "恢复监听"))
            .accessibilityLabel(localized(monitoringMode == .active ? "暂停监听" : "恢复监听"))

            Button {
                Task {
                    await store.refresh(notificationPolicy: .baseline)
                    await codexUsageStore.refresh()
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .disabled(store.isRefreshing)
            .help("刷新任务状态")
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
    }

    private var taskCountLabel: ThreadCountLabel {
        let label = ThreadCountFormatter.label(for: store.snapshots.map(\.status))
        let runningCount = store.snapshots.count(where: { $0.status == .running })
        let explanation: String
        if runningCount == 1 {
            explanation = AppLocalization.formatted(
                "1 个任务正在运行，共显示 %lld 个任务",
                locale: locale,
                store.snapshots.count
            )
        } else {
            explanation = AppLocalization.formatted(
                "%lld 个任务正在运行，共显示 %lld 个任务",
                locale: locale,
                runningCount,
                store.snapshots.count
            )
        }
        return ThreadCountLabel(
            displayText: label.displayText,
            explanation: explanation
        )
    }

    private var monitoringSchedule: MonitoringSchedule {
        let settings = DisplaySettings(
            refreshIntervalSeconds: refreshIntervalSeconds,
            maximumTaskCount: maximumTaskCount
        )
        return MonitoringSchedule(
            mode: monitoringMode,
            refreshIntervalSeconds: settings.refreshIntervalSeconds
        )
    }

    @ViewBuilder
    private var content: some View {
        if store.snapshots.isEmpty {
            ContentUnavailableView(
                localized(store.showsFavoritesOnly ? "暂无收藏任务" : "暂无 Codex 任务"),
                systemImage: store.showsFavoritesOnly ? "star" : "list.bullet.rectangle"
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(store.snapshots.enumerated()), id: \.element.id) { index, snapshot in
                        let isExpanded = store.expandedThreadIDs.contains(snapshot.id)
                        let isRestoringArchive = store.isRestoringArchive(snapshot.id)
                        VStack(spacing: 0) {
                            ThreadRowView(
                                snapshot: snapshot,
                                isPinned: store.isPinned(snapshot.id),
                                isFavorite: store.isFavorite(snapshot.id),
                                isRestoringArchive: isRestoringArchive,
                                isSubagentExpanded: isExpanded,
                                usesColorBlindSafeIndicators: usesColorBlindSafeStatusIndicators,
                                canOpenInCodex: !snapshot.isArchived && !isRestoringArchive,
                                openInCodex: {
                                    accessibilityPermissionStore.openTask(
                                        threadID: snapshot.id,
                                        isArchived: snapshot.isArchived
                                    )
                                },
                                toggleSubagents: {
                                    store.toggleExpansion(for: snapshot.id)
                                    Task { await store.refresh(notificationPolicy: .baseline) }
                                }
                            )
                            .contextMenu {
                                Button {
                                    copySessionID(snapshot.id)
                                } label: {
                                    Label(
                                        localized("复制会话 ID"),
                                        systemImage: "document.on.document"
                                    )
                                }

                                Divider()

                                if ArchiveRestoreAvailability.current.isEnabled,
                                   snapshot.isArchived,
                                   store.isFavorite(snapshot.id) {
                                    Button {
                                        pendingArchiveRestore = snapshot
                                    } label: {
                                    Label(
                                            localized(isRestoringArchive ? "正在恢复" : "恢复为激活状态"),
                                            systemImage: "arrow.uturn.backward.circle"
                                        )
                                    }
                                    .disabled(isRestoringArchive)

                                    Divider()
                                }

                                Button {
                                    store.toggleFavorite(for: snapshot.id)
                                    Task { await store.refresh(notificationPolicy: .baseline) }
                                } label: {
                                    Label(
                                        localized(store.isFavorite(snapshot.id) ? "取消收藏" : "收藏会话"),
                                        systemImage: store.isFavorite(snapshot.id) ? "star.slash" : "star"
                                    )
                                }
                                .disabled(isRestoringArchive)

                                Button {
                                    store.togglePin(for: snapshot.id)
                                    Task { await store.refresh(notificationPolicy: .baseline) }
                                } label: {
                                    Label(
                                        localized(store.isPinned(snapshot.id) ? "取消置顶" : "置顶任务"),
                                        systemImage: store.isPinned(snapshot.id) ? "pin.slash" : "pin"
                                    )
                                }
                                .disabled(isRestoringArchive)

                                Divider()

                                Button(role: .destructive) {
                                    store.ignore(snapshot.id)
                                    Task { await store.refresh(notificationPolicy: .baseline) }
                                } label: {
                                    Label("忽略此任务", systemImage: "eye.slash")
                                }
                                .disabled(isRestoringArchive)
                            }

                            if isExpanded {
                                Divider().padding(.leading, 42)
                                if snapshot.subagents.isEmpty {
                                    SubagentLoadingRow(
                                        isRefreshing: store.isRefreshing,
                                        hasError: store.errorMessage != nil
                                    )
                                } else {
                                    ForEach(Array(snapshot.subagents.enumerated()), id: \.element.id) { childIndex, subagent in
                                        SubagentRowView(
                                            snapshot: subagent,
                                            usesColorBlindSafeIndicators: usesColorBlindSafeStatusIndicators
                                        )
                                        if childIndex < snapshot.subagents.count - 1 {
                                            Divider().padding(.leading, 50)
                                        }
                                    }
                                }
                            }
                        }
                        if index < store.snapshots.count - 1 {
                            Divider().padding(.leading, 42)
                        }
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let errorMessage = store.errorMessage {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(AppLocalization.userFacing(errorMessage, locale: locale))
                    .lineLimit(1)
                    .help(AppLocalization.userFacing(errorMessage, locale: locale))
            } else if monitoringMode == .paused {
                Image(systemName: "pause.circle.fill")
                    .help(footerStatusDescription)
                    .accessibilityLabel(footerStatusDescription)
            } else if let refreshedAt = store.lastRefreshedAt {
                Image(systemName: store.isRefreshing ? "arrow.triangle.2.circlepath" : "checkmark.circle")
                    .help(footerStatusDescription(for: refreshedAt))
                    .accessibilityLabel(footerStatusDescription(for: refreshedAt))
            } else {
                ProgressView()
                    .controlSize(.mini)
                    .help(localized("正在读取任务"))
                    .accessibilityLabel(localized("正在读取任务"))
            }

            Text("｜")
                .foregroundStyle(.tertiary)

            usageLabel

            ResetSignalBell(store: resetSignalStore)

            Spacer(minLength: 4)

            if let update = updateCheckStore.availableUpdate {
                Link(destination: update.releaseURL) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .help(updateAvailableLabel(update))
                .accessibilityLabel(updateAvailableLabel(update))

                if store.dataSourceHealth != nil {
                    Divider()
                        .frame(height: 14)
                }
            }

            if let dataSourceHealth = store.dataSourceHealth {
                DataSourceHealthButton(report: dataSourceHealth)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .frame(height: 32)
    }

    @ViewBuilder
    private var usageLabel: some View {
        if let usage = codexUsageStore.snapshot {
            let window = usage.windowDurationMinutes.map(usageWindowLabel) ?? localized("用量")
            let reset = usage.resetsAt.map(usageResetLabel) ?? localized("--")
            Text(AppLocalization.formatted(
                "剩余用量：%lld%%/%@/%@",
                locale: locale,
                usage.remainingPercent,
                window,
                reset
            ))
            .lineLimit(1)
            .help(localized("实验性账户用量数据，每 60 秒更新一次"))
        } else {
            Text(localized("用量不可用"))
                .help(localized("无法读取当前 Codex 账户用量"))
        }
    }

    private func usageWindowLabel(_ minutes: Int) -> String {
        if minutes > 0, minutes % (7 * 24 * 60) == 0 {
            return localized("周")
        }
        if minutes > 0, minutes % (24 * 60) == 0 {
            return AppLocalization.formatted("%lld 天", locale: locale, minutes / (24 * 60))
        }
        return AppLocalization.formatted("%lld 分钟", locale: locale, minutes)
    }

    private func usageResetLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private var footerStatusDescription: String {
        if monitoringMode == .paused {
            if let refreshedAt = store.lastRefreshedAt {
                return AppLocalization.formatted(
                    "监听已暂停 · 上次更新 %@",
                    locale: locale,
                    refreshedAt.formatted(Date.FormatStyle(date: .omitted, time: .standard).locale(locale))
                )
            }
            return localized("监听已暂停 · 尚未更新")
        }
        return localized("正在读取任务")
    }

    private func footerStatusDescription(for refreshedAt: Date) -> String {
        AppLocalization.formatted(
            "更新于 %@",
            locale: locale,
            refreshedAt.formatted(Date.FormatStyle(date: .omitted, time: .standard).locale(locale))
        )
    }

    private var archiveRestoreConfirmationIsPresented: Binding<Bool> {
        Binding(
            get: { pendingArchiveRestore != nil },
            set: { isPresented in
                if !isPresented {
                    pendingArchiveRestore = nil
                }
            }
        )
    }

    private var archiveRestoreFeedbackIsPresented: Binding<Bool> {
        Binding(
            get: { store.archiveRestoreFeedback != nil },
            set: { isPresented in
                if !isPresented {
                    store.dismissArchiveRestoreFeedback()
                }
            }
        )
    }

    private var taskOpenFailureIsPresented: Binding<Bool> {
        Binding(
            get: {
                accessibilityPermissionStore.taskOpenResult?
                    .shouldPresentFailure == true
            },
            set: { isPresented in
                if !isPresented {
                    accessibilityPermissionStore.dismissTaskOpenResult()
                }
            }
        )
    }

    private var taskOpenFailureMessage: String {
        guard let result = accessibilityPermissionStore.taskOpenResult else { return "" }
        return TaskOpenPresentation.message(for: result, locale: locale)
    }

    private var archiveRestoreFeedbackTitle: String {
        switch store.archiveRestoreFeedback {
        case .success:
            localized("恢复请求已完成")
        case .failure:
            localized("恢复失败")
        case nil:
            ""
        }
    }

    private var archiveRestoreFeedbackMessage: String {
        switch store.archiveRestoreFeedback {
        case .success:
            localized("任务已恢复，收藏状态保持不变。当前 Codex App 可能不会把旧会话重新加入侧边栏。")
        case let .failure(_, message):
            AppLocalization.userFacing(message, locale: locale)
        case nil:
            ""
        }
    }

    private func localized(_ source: String) -> String {
        AppLocalization.string(source, locale: locale)
    }

    private func copySessionID(_ sessionID: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(sessionID, forType: .string)
    }

    private func updateAvailableLabel(_ update: AvailableUpdate) -> String {
        AppLocalization.formatted(
            "发现新版本 v%@",
            locale: locale,
            update.version.description
        )
    }
}

private struct MonitoringSchedule: Equatable {
    let mode: MonitoringMode
    let refreshIntervalSeconds: Int
}
