import Foundation
import ThreadBeaconCore

private func temporaryDefaults() -> UserDefaults {
    let suite = "reset-signal-tests-\(UUID().uuidString)"
    UserDefaults().removePersistentDomain(forName: suite)
    return UserDefaults(suiteName: suite)!
}

let resetSignalSettingsRepositoryTests = [
    TestCase(name: "reset settings repository returns defaults when empty") {
        let defaults = temporaryDefaults()
        let settings = ResetSignalSettingsRepository(defaults: defaults).load()
        try expect(settings.enabled == true, "enabled should default to true when unset")
        try expect(settings.externalForecastEnabled == true, "external forecast should default to true")
        try expect(settings.lookbackHours == 24, "lookback should default to 24h when unset")
        try expect(settings.scoreThreshold == 0.5, "score threshold should default to 0.5 when unset")
        try expect(settings.accountMode == .auto, "account mode should default to auto")
        try expect(settings.plusWindowMinutes == 10_080, "plus window should default to weekly when unset")
        try expect(settings.audibleChime == false, "audible chime should default to false")
    },
    TestCase(name: "reset settings repository round trips custom values") {
        let defaults = temporaryDefaults()
        let repo = ResetSignalSettingsRepository(defaults: defaults)
        repo.save(ResetSignalSettings(
            enabled: false,
            externalForecastEnabled: false,
            lookbackHours: 48,
            scoreThreshold: 0.7,
            accountMode: .forcePlus,
            lowRemainingThreshold: 15,
            highRemainingThreshold: 80,
            minimumJump: 50,
            plusWindowMinutes: 10_080,
            audibleChime: true
        ))

        let loaded = repo.load()
        try expect(loaded.enabled == false, "enabled should round trip")
        try expect(loaded.externalForecastEnabled == false, "external forecast should round trip")
        try expect(loaded.lookbackHours == 48, "lookback should round trip")
        try expect(loaded.scoreThreshold == 0.7, "score threshold should round trip")
        try expect(loaded.accountMode == .forcePlus, "account mode should round trip")
        try expect(loaded.minimumJump == 50, "minimum jump should round trip")
        try expect(loaded.audibleChime == true, "audible chime should round trip")
    },
    TestCase(name: "reset settings repository clamps invalid persisted values") {
        let defaults = temporaryDefaults()
        defaults.set(7, forKey: ResetSignalPreferenceKeys.lookbackHours)       // 不在支持列表
        defaults.set(0.123, forKey: ResetSignalPreferenceKeys.scoreThreshold)  // 不在支持列表
        defaults.set("bogus", forKey: ResetSignalPreferenceKeys.accountMode)   // 非法枚举

        let settings = ResetSignalSettingsRepository(defaults: defaults).load()
        try expect(settings.lookbackHours == 24, "unsupported lookback should fall back to default")
        try expect(settings.scoreThreshold == 0.5, "unsupported score threshold should fall back to default")
        try expect(settings.accountMode == .auto, "invalid account mode should fall back to auto")
    }
]
