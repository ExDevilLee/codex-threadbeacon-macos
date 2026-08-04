import Foundation

/// 本机重置检测阈值（独立出来便于随设置变化注入，且不丢失 detector 的去重状态）。
public struct ResetSignalThresholds: Equatable, Sendable {
    public let lowRemainingThreshold: Int
    public let highRemainingThreshold: Int
    public let minimumJump: Int

    public init(lowRemainingThreshold: Int, highRemainingThreshold: Int, minimumJump: Int) {
        self.lowRemainingThreshold = lowRemainingThreshold
        self.highRemainingThreshold = highRemainingThreshold
        self.minimumJump = minimumJump
    }
}

/// 纯逻辑的本机重置检测器（仿 `SoundNotificationTracker`）。
///
/// 输入是每 60s 一次的 `CodexUsageSnapshot` 流，输出是至多一次"额度回升"事件。
/// 关键设计：仅当 `accountContext == .plusLocal` 时才更新基线与判定 —— 这样
/// Lee 切到中转站期间不会用中转站的剩余额度污染"上一帧"，回到 PLUS 后能正确
/// 捕捉到"之前耗尽 → 现在回升"的跳变。
public struct ResetSignalDetector: Sendable {
    public private(set) var lastSnapshot: CodexUsageSnapshot?
    public private(set) var seenResetIDs: [String]
    private let maximumHistoryCount: Int

    public init(initialSeenResetIDs: [String] = [], maximumHistoryCount: Int = 256) {
        self.maximumHistoryCount = max(1, maximumHistoryCount)
        self.lastSnapshot = nil
        self.seenResetIDs = Array(initialSeenResetIDs.suffix(self.maximumHistoryCount))
    }

    /// 观察一帧用量快照；满足条件时返回一次重置事件，否则 nil。
    public mutating func observe(
        _ snapshot: CodexUsageSnapshot,
        at now: Date,
        accountContext: CodexAccountContext,
        thresholds: ResetSignalThresholds
    ) -> ResetSignalEvent? {
        // 中转站 / 不确定账号：不更新基线，本机不判定（交给外部预报兜底）。
        guard accountContext == .plusLocal else { return nil }
        defer { lastSnapshot = snapshot }

        // 首次 PLUS 轮询只建基线。
        guard let previous = lastSnapshot else { return nil }
        // 必须确实耗尽过，再大幅回升，才算一次重置 / 回升。
        guard previous.remainingPercent <= thresholds.lowRemainingThreshold else { return nil }
        guard snapshot.remainingPercent >= thresholds.highRemainingThreshold else { return nil }

        // 窗口证据：新窗口优先；resetsAt 任一缺失时回退到涨幅。
        let advancedWindow: Bool
        if let previousReset = previous.resetsAt, let nextReset = snapshot.resetsAt {
            advancedWindow = nextReset > previousReset
        } else {
            advancedWindow = (snapshot.remainingPercent - previous.remainingPercent) >= thresholds.minimumJump
        }
        guard advancedWindow else { return nil }

        // 去重：同一窗口只触发一次。
        let eventID = "reset:" + Self.windowKey(for: snapshot.resetsAt, remainingPercent: snapshot.remainingPercent, now: now)
        guard !seenResetIDs.contains(eventID) else { return nil }

        seenResetIDs.append(eventID)
        seenResetIDs = Self.bounded(seenResetIDs, cap: maximumHistoryCount)

        return ResetSignalEvent(
            id: eventID,
            occurredAt: now,
            source: .localConfirmed,
            effectiveAt: snapshot.resetsAt,
            remainingPercent: snapshot.remainingPercent
        )
    }

    /// 清空基线与去重集合（例如用户手动消除、或长期未观测到 PLUS）。
    public mutating func reset() {
        lastSnapshot = nil
        seenResetIDs.removeAll(keepingCapacity: false)
    }

    /// 仅供测试/调试观察内部状态使用。
    public mutating func clearHistory() {
        seenResetIDs.removeAll(keepingCapacity: false)
    }

    static func windowKey(for resetsAt: Date?, remainingPercent: Int, now: Date) -> String {
        if let resetsAt {
            let seconds = Int(resetsAt.timeIntervalSince1970.rounded())
            return "w\(seconds)"
        }
        // 没有 resetsAt 时，用"剩余额度 + 当天"作弱标识，避免同一天同额度重复触发。
        let day = Int(now.timeIntervalSince1970 / 86_400)
        return "p\(remainingPercent)d\(day)"
    }

    private static func bounded(_ ids: [String], cap: Int) -> [String] {
        var unique: [String] = []
        var seen = Set<String>()
        for id in ids where seen.insert(id).inserted { unique.append(id) }
        return Array(unique.suffix(cap))
    }
}
