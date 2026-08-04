import Foundation

/// 当前 `account/rateLimits/read` 读到的是哪一种账号。
///
/// ThreadBeacon 被动解析 rateLimits 的形态来判断，不修改 Codex 本身配置，
/// 因此无论 Lee 把中转站接在哪一层都能兼容。详见 `CodexAccountResolver`。
public enum CodexAccountContext: String, Equatable, Sendable {
    /// 命中 PLUS / 付费 OpenAI 账号，本机重置检测可信。
    case plusLocal
    /// 读到的是中转站 / 第三方代理账号，本机信号不反映 PLUS 真实状态。
    case relayLocal
    /// 无法判断，只能依赖外部预报。
    case uncertain
}

/// 用户在设置里手动指定的账号模式（优先级最高）。
public enum ResetSignalAccountMode: String, Equatable, Sendable, CaseIterable {
    case auto
    case forcePlus
    case forceRelay
}

/// 重置信号的来源 / 置信度，决定铃铛图标配色与 popover 文案。
public enum ResetSignalSource: String, Equatable, Sendable, Codable {
    /// 本机 rateLimits 观测到额度从耗尽回升（最可信）。
    case localConfirmed
    /// 外部预报命中（账号无关；本机处于中转站 / 不确定时兜底）。
    case externalOnly
    /// 信号弱或无法确认。
    case uncertain
}

/// 一次"额度重置 / 回升"事件。既是内存里的信号，也是落盘日志的一条记录。
public struct ResetSignalEvent: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let occurredAt: Date
    public let source: ResetSignalSource
    /// 触发该事件的窗口重置时刻：本机来源时来自 `resetsAt`，外部来源时为推文 pubDate。
    public let effectiveAt: Date?
    /// 触发时观测到的剩余额度百分比（仅本机来源）。
    public let remainingPercent: Int?
    /// 外部来源时的补充信息（预报分数 / 推文摘要）。
    public let detail: String?

    public init(
        id: String,
        occurredAt: Date,
        source: ResetSignalSource,
        effectiveAt: Date? = nil,
        remainingPercent: Int? = nil,
        detail: String? = nil
    ) {
        self.id = id
        self.occurredAt = occurredAt
        self.source = source
        self.effectiveAt = effectiveAt
        self.remainingPercent = remainingPercent
        self.detail = detail
    }
}

/// 铃铛的综合显示状态，由 store 结合 `lastResetEvent` + lookback 计算。
public enum ResetSignalDisplayState: Equatable, Sendable {
    case hidden
    case localConfirmed(ResetSignalEvent)
    case externalOnly(ResetSignalEvent)
    case uncertain(ResetSignalEvent)

    /// 是否需要在 footer 显示铃铛。
    public var isBellVisible: Bool {
        switch self {
        case .hidden:
            return false
        case .localConfirmed, .externalOnly, .uncertain:
            return true
        }
    }

    /// 关联的事件（若可见）。
    public var event: ResetSignalEvent? {
        switch self {
        case .hidden:
            return nil
        case .localConfirmed(let event), .externalOnly(let event), .uncertain(let event):
            return event
        }
    }
}
