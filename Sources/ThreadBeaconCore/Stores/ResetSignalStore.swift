import Combine
import Foundation

/// 重置信号铃铛的总线 store：组合本机检测器 + 账号识别 + 外部预报 + 历史 + 设置。
///
/// - 本机回升（`localConfirmed`）为主信号：仅当账号判定为 PLUS 时才触发。
/// - 外部预报（`externalOnly`）为兜底：账号无关，本机处于中转站 / 不确定时采用。
/// - 铃铛在 lookback 窗口内可见，过期自动隐藏；用户可手动消除。
@MainActor
public final class ResetSignalStore: ObservableObject {
    @Published public private(set) var lastResetEvent: ResetSignalEvent?
    @Published public private(set) var accountContext: CodexAccountContext = .uncertain
    @Published public private(set) var displayState: ResetSignalDisplayState = .hidden

    private var detector: ResetSignalDetector
    private var settings: ResetSignalSettings
    private let logStore: ResetEventLogStore
    private let fetchForecast: @Sendable (Date, TimeInterval, Double) async throws -> [ResetForecastEvent]
    private let now: @Sendable () -> Date
    private let forecastInterval: TimeInterval
    private var lastForecastAt: Date?

    /// 本机确诊重置时的回调（App 层用它播放可选提示音；仅在 audibleChime 开启时接线）。
    public var onLocalConfirmed: (@MainActor (ResetSignalEvent) -> Void)?

    public init(
        settings: ResetSignalSettings = ResetSignalSettings(),
        logStore: ResetEventLogStore = ResetEventLogStore(),
        fetchForecast: @escaping @Sendable (Date, TimeInterval, Double) async throws -> [ResetForecastEvent] = {
            try await ResetForecastService().recentEvents(now: $0, lookbackSeconds: $1, scoreThreshold: $2)
        },
        now: @escaping @Sendable () -> Date = Date.init,
        forecastInterval: TimeInterval = 900
    ) {
        self.settings = settings
        self.logStore = logStore
        self.fetchForecast = fetchForecast
        self.now = now
        self.forecastInterval = forecastInterval
        self.detector = ResetSignalDetector(initialSeenResetIDs: logStore.recentEventIDs)

        // 启动时用历史日志回填最近事件（若仍在 lookback 内）。
        if let latest = logStore.entries.first {
            let lookback = TimeInterval(settings.lookbackHours * 3600)
            if now().timeIntervalSince(latest.occurredAt) <= lookback {
                lastResetEvent = latest
            }
        }
        updateDisplayState()
    }

    /// 由 60s 用量循环驱动。传入 nil 表示读不到用量（账号降级为 uncertain）。
    public func observeUsage(_ snapshot: CodexUsageSnapshot?) {
        let nowDate = now()
        guard settings.enabled else {
            updateDisplayState()
            return
        }

        guard let snapshot else {
            accountContext = .uncertain
            pruneExpired(now: nowDate)
            updateDisplayState()
            return
        }

        accountContext = CodexAccountResolver.resolve(
            windowDurationMinutes: snapshot.windowDurationMinutes,
            accountLabel: snapshot.accountLabel,
            manualOverride: settings.accountMode,
            plusWindowMinutes: settings.plusWindowMinutes
        )

        if let event = detector.observe(
            snapshot,
            at: nowDate,
            accountContext: accountContext,
            thresholds: settings.detectorThresholds
        ) {
            logStore.record(event)
            lastResetEvent = event
            onLocalConfirmed?(event)
        }

        pruneExpired(now: nowDate)
        updateDisplayState()
    }

    /// 由独立的 15 分钟循环驱动。失败时静默降级，绝不阻塞 UI。
    public func refreshForecast() async {
        let nowDate = now()
        guard settings.enabled, settings.externalForecastEnabled else { return }
        if let last = lastForecastAt, nowDate.timeIntervalSince(last) < forecastInterval {
            return
        }
        lastForecastAt = nowDate

        let lookback = TimeInterval(settings.lookbackHours * 3600)
        let events: [ResetForecastEvent]
        do {
            events = try await fetchForecast(nowDate, lookback, settings.scoreThreshold)
        } catch {
            return
        }
        let newest = events.first { event in
            guard let acknowledgedAt = logStore.acknowledgedExternalForecastAt else { return true }
            return event.pubDate > acknowledgedAt
        }
        guard let newest else { return }

        // 外部事件仅在本机未确诊（非 PLUS，或尚无 localConfirmed）时作为兜底采用，
        // 且只在新于当前事件时覆盖，避免把更强的本机确诊冲掉。
        let hasLocalConfirm = lastResetEvent?.source == .localConfirmed
        guard accountContext != .plusLocal || !hasLocalConfirm else { return }
        if let current = lastResetEvent, newest.pubDate <= current.occurredAt {
            return
        }

        lastResetEvent = ResetSignalEvent(
            id: "forecast:\(newest.link ?? newest.title)",
            occurredAt: newest.pubDate,
            source: .externalOnly,
            effectiveAt: nil,
            remainingPercent: nil,
            detail: newest.title
        )
        pruneExpired(now: nowDate)
        updateDisplayState()
    }

    /// 用户手动消除（"已切回 PLUS / 知道了"）。
    public func dismiss() {
        if let event = lastResetEvent, event.source == .externalOnly {
            logStore.acknowledgeExternalForecast(at: event.occurredAt)
        }
        lastResetEvent = nil
        updateDisplayState()
    }

    /// 仅供"测试提醒"按钮使用：临时塞入一条预览事件，不写日志、不去重，会被 dismiss/过期清除。
    public func presentPreview() {
        lastResetEvent = ResetSignalEvent(
            id: "preview",
            occurredAt: now(),
            source: .localConfirmed,
            effectiveAt: nil,
            remainingPercent: 95,
            detail: "（预览）这是一条测试重置提醒"
        )
        updateDisplayState()
    }

    public func updateSettings(_ settings: ResetSignalSettings) {
        self.settings = settings
        pruneExpired(now: now())
        updateDisplayState()
    }

    public func currentSettings() -> ResetSignalSettings {
        settings
    }

    private func pruneExpired(now: Date) {
        let lookback = TimeInterval(settings.lookbackHours * 3600)
        if let event = lastResetEvent, now.timeIntervalSince(event.occurredAt) > lookback {
            lastResetEvent = nil
        }
    }

    private func updateDisplayState() {
        guard settings.enabled, let event = lastResetEvent else {
            displayState = .hidden
            return
        }
        switch event.source {
        case .localConfirmed:
            displayState = .localConfirmed(event)
        case .externalOnly:
            displayState = .externalOnly(event)
        case .uncertain:
            displayState = .uncertain(event)
        }
    }
}
