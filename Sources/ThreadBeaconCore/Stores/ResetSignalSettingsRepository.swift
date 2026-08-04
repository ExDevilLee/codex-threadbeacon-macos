import Foundation

public enum ResetSignalPreferenceKeys {
    public static let enabled = "resetSignalEnabled"
    public static let externalForecastEnabled = "resetSignalExternalForecastEnabled"
    public static let lookbackHours = "resetSignalLookbackHours"
    public static let scoreThreshold = "resetSignalScoreThreshold"
    public static let accountMode = "resetSignalAccountMode"
    public static let lowRemainingThreshold = "resetSignalLowRemainingThreshold"
    public static let highRemainingThreshold = "resetSignalHighRemainingThreshold"
    public static let minimumJump = "resetSignalMinimumJump"
    public static let plusWindowMinutes = "resetSignalPlusWindowMinutes"
    public static let audibleChime = "resetSignalAudibleChime"
}

/// 重置信号设置的持久化（仿 `DisplaySettingsRepository`）。
/// 默认为 true 的布尔用 object-nil 判定，避免 UserDefaults 缺省 false 的坑。
public struct ResetSignalSettingsRepository {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> ResetSignalSettings {
        let enabled = boolOrDefault(key: ResetSignalPreferenceKeys.enabled, default: ResetSignalSettings.defaultEnabled)
        let externalForecastEnabled = boolOrDefault(
            key: ResetSignalPreferenceKeys.externalForecastEnabled,
            default: ResetSignalSettings.defaultExternalForecastEnabled
        )
        let audibleChime = boolOrDefault(
            key: ResetSignalPreferenceKeys.audibleChime,
            default: ResetSignalSettings.defaultAudibleChime
        )

        return ResetSignalSettings(
            enabled: enabled,
            externalForecastEnabled: externalForecastEnabled,
            lookbackHours: intOrDefault(
                key: ResetSignalPreferenceKeys.lookbackHours,
                default: ResetSignalSettings.defaultLookbackHours
            ),
            scoreThreshold: doubleOrDefault(
                key: ResetSignalPreferenceKeys.scoreThreshold,
                default: ResetSignalSettings.defaultScoreThreshold
            ),
            accountMode: ResetSignalAccountMode(
                rawValue: defaults.string(forKey: ResetSignalPreferenceKeys.accountMode) ?? ""
            ) ?? .auto,
            lowRemainingThreshold: intOrDefault(
                key: ResetSignalPreferenceKeys.lowRemainingThreshold,
                default: ResetSignalSettings.defaultLowRemainingThreshold
            ),
            highRemainingThreshold: intOrDefault(
                key: ResetSignalPreferenceKeys.highRemainingThreshold,
                default: ResetSignalSettings.defaultHighRemainingThreshold
            ),
            minimumJump: intOrDefault(
                key: ResetSignalPreferenceKeys.minimumJump,
                default: ResetSignalSettings.defaultMinimumJump
            ),
            plusWindowMinutes: intOrDefault(
                key: ResetSignalPreferenceKeys.plusWindowMinutes,
                default: ResetSignalSettings.defaultPlusWindowMinutes
            ),
            audibleChime: audibleChime
        )
    }

    public func save(_ settings: ResetSignalSettings) {
        defaults.set(settings.enabled, forKey: ResetSignalPreferenceKeys.enabled)
        defaults.set(settings.externalForecastEnabled, forKey: ResetSignalPreferenceKeys.externalForecastEnabled)
        defaults.set(settings.lookbackHours, forKey: ResetSignalPreferenceKeys.lookbackHours)
        defaults.set(settings.scoreThreshold, forKey: ResetSignalPreferenceKeys.scoreThreshold)
        defaults.set(settings.accountMode.rawValue, forKey: ResetSignalPreferenceKeys.accountMode)
        defaults.set(settings.lowRemainingThreshold, forKey: ResetSignalPreferenceKeys.lowRemainingThreshold)
        defaults.set(settings.highRemainingThreshold, forKey: ResetSignalPreferenceKeys.highRemainingThreshold)
        defaults.set(settings.minimumJump, forKey: ResetSignalPreferenceKeys.minimumJump)
        defaults.set(settings.plusWindowMinutes, forKey: ResetSignalPreferenceKeys.plusWindowMinutes)
        defaults.set(settings.audibleChime, forKey: ResetSignalPreferenceKeys.audibleChime)
    }

    private func boolOrDefault(key: String, default defaultValue: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? defaultValue : defaults.bool(forKey: key)
    }

    private func intOrDefault(key: String, default defaultValue: Int) -> Int {
        defaults.object(forKey: key) == nil ? defaultValue : defaults.integer(forKey: key)
    }

    private func doubleOrDefault(key: String, default defaultValue: Double) -> Double {
        defaults.object(forKey: key) == nil ? defaultValue : defaults.double(forKey: key)
    }
}
