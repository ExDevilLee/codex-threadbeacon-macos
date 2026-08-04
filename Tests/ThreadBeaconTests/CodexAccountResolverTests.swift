import Foundation
import ThreadBeaconCore

let codexAccountResolverTests = [
    TestCase(name: "account resolver forces plus when override is forcePlus") {
        let context = CodexAccountResolver.resolve(
            windowDurationMinutes: 1_440,
            accountLabel: "some-relay",
            manualOverride: .forcePlus
        )
        try expect(context == .plusLocal, "forcePlus must win over every other signal")
    },
    TestCase(name: "account resolver forces relay when override is forceRelay") {
        let context = CodexAccountResolver.resolve(
            windowDurationMinutes: 10_080,
            accountLabel: "ChatGPT Plus",
            manualOverride: .forceRelay
        )
        try expect(context == .relayLocal, "forceRelay must win over every other signal")
    },
    TestCase(name: "account resolver maps explicit plus label in auto mode") {
        let context = CodexAccountResolver.resolve(
            windowDurationMinutes: 1_440,
            accountLabel: "ChatGPT Plus",
            manualOverride: .auto
        )
        try expect(context == .plusLocal, "plus label should classify as plus even with non-weekly window")
    },
    TestCase(name: "account resolver maps explicit relay label in auto mode") {
        let context = CodexAccountResolver.resolve(
            windowDurationMinutes: 10_080,
            accountLabel: "my-relay-proxy",
            manualOverride: .auto
        )
        try expect(context == .relayLocal, "relay label should classify as relay even with weekly window")
    },
    TestCase(name: "account resolver uses weekly window heuristic without a label") {
        let plus = CodexAccountResolver.resolve(
            windowDurationMinutes: 10_080,
            accountLabel: nil,
            manualOverride: .auto
        )
        let relay = CodexAccountResolver.resolve(
            windowDurationMinutes: 1_440,
            accountLabel: nil,
            manualOverride: .auto
        )
        try expect(plus == .plusLocal, "weekly window should infer plus")
        try expect(relay == .relayLocal, "non-weekly window should infer relay")
    },
    TestCase(name: "account resolver falls back to uncertain with no signals") {
        let context = CodexAccountResolver.resolve(
            windowDurationMinutes: nil,
            accountLabel: nil,
            manualOverride: .auto
        )
        try expect(context == .uncertain, "absence of all signals must be uncertain")
    }
]
