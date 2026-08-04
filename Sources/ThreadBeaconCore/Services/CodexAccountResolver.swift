import Foundation

/// 被动判断"当前 rateLimits 读到的是 PLUS 账号还是中转站账号"的纯解析器。
///
/// 只读 rateLimits 的形态（显式 plan 标签 / 窗口长度），不改 Codex 配置，
/// 因此无论 Lee 把中转站接在哪一层都能兼容。优先级：
/// 1. 手动 override（设置里选）
/// 2. Step-0 探测到的显式 plan 标签
/// 3. 窗口长度启发式（PLUS = 周窗口 10080 分钟）
/// 4. 默认 `.uncertain`
public enum CodexAccountResolver {
    private static let plusTerms = [
        "plus", "chatgpt plus", "pro", "team", "enterprise", "openai", "paid"
    ]
    private static let relayTerms = [
        "relay", "proxy", "custom", "reseller", "third-party", "thirdparty", "中转", "第三方"
    ]

    public static func resolve(
        windowDurationMinutes: Int?,
        accountLabel: String?,
        manualOverride: ResetSignalAccountMode,
        plusWindowMinutes: Int = ResetSignalSettings.defaultPlusWindowMinutes
    ) -> CodexAccountContext {
        switch manualOverride {
        case .forcePlus:
            return .plusLocal
        case .forceRelay:
            return .relayLocal
        case .auto:
            break
        }

        // Tier 1：显式 plan 标签（需 Step-0 探测确认字段名后激活）。
        if let label = accountLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            let lower = label.lowercased()
            if relayTerms.contains(where: { lower.contains($0) }) {
                return .relayLocal
            }
            if plusTerms.contains(where: { lower.contains($0) }) {
                return .plusLocal
            }
        }

        // Tier 2：窗口长度启发式。PLUS 是周窗口（10080 分钟）。
        guard let minutes = windowDurationMinutes, minutes > 0 else {
            return .uncertain
        }
        if plusWindowMinutes > 0, minutes == plusWindowMinutes || minutes % plusWindowMinutes == 0 {
            return .plusLocal
        }
        return .relayLocal
    }
}
