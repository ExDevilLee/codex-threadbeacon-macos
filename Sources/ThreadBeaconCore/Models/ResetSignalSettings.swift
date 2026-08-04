import Foundation

/// 重置信号铃铛的用户设置。仿 `DisplaySettings`：默认值集中在 static let，init 里做校验/钳制。
public struct ResetSignalSettings: Equatable, Sendable {
    public static let supportedLookbackHours = [6, 12, 24, 48]
    public static let supportedScoreThresholds: [Double] = [0.3, 0.5, 0.7]

    public static let defaultEnabled = true
    public static let defaultExternalForecastEnabled = true
    public static let defaultLookbackHours = 24
    public static let defaultScoreThreshold = 0.5
    public static let defaultAccountMode: ResetSignalAccountMode = .auto
    public static let defaultLowRemainingThreshold = 20
    public static let defaultHighRemainingThreshold = 70
    public static let defaultMinimumJump = 40
    public static let defaultPlusWindowMinutes = 10_080
    public static let defaultAudibleChime = false

    public let enabled: Bool
    public let externalForecastEnabled: Bool
    public let lookbackHours: Int
    public let scoreThreshold: Double
    public let accountMode: ResetSignalAccountMode
    public let lowRemainingThreshold: Int
    public let highRemainingThreshold: Int
    public let minimumJump: Int
    public let plusWindowMinutes: Int
    public let audibleChime: Bool

    public init(
        enabled: Bool = Self.defaultEnabled,
        externalForecastEnabled: Bool = Self.defaultExternalForecastEnabled,
        lookbackHours: Int = Self.defaultLookbackHours,
        scoreThreshold: Double = Self.defaultScoreThreshold,
        accountMode: ResetSignalAccountMode = Self.defaultAccountMode,
        lowRemainingThreshold: Int = Self.defaultLowRemainingThreshold,
        highRemainingThreshold: Int = Self.defaultHighRemainingThreshold,
        minimumJump: Int = Self.defaultMinimumJump,
        plusWindowMinutes: Int = Self.defaultPlusWindowMinutes,
        audibleChime: Bool = Self.defaultAudibleChime
    ) {
        self.enabled = enabled
        self.externalForecastEnabled = externalForecastEnabled
        self.lookbackHours = Self.supportedLookbackHours.contains(lookbackHours)
            ? lookbackHours
            : Self.defaultLookbackHours
        self.scoreThreshold = Self.supportedScoreThresholds.contains(scoreThreshold)
            ? scoreThreshold
            : Self.defaultScoreThreshold
        self.accountMode = accountMode
        self.lowRemainingThreshold = max(0, min(60, lowRemainingThreshold))
        self.highRemainingThreshold = max(50, min(100, highRemainingThreshold))
        self.minimumJump = max(10, min(100, minimumJump))
        self.plusWindowMinutes = max(60, plusWindowMinutes)
        self.audibleChime = audibleChime
    }

    /// 本机检测器的阈值集合，便于注入。
    var detectorThresholds: ResetSignalThresholds {
        ResetSignalThresholds(
            lowRemainingThreshold: lowRemainingThreshold,
            highRemainingThreshold: highRemainingThreshold,
            minimumJump: minimumJump
        )
    }
}
