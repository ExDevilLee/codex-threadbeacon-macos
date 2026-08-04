import Foundation
import ThreadBeaconCore

private let defaultThresholds = ResetSignalThresholds(lowRemainingThreshold: 20, highRemainingThreshold: 70, minimumJump: 40)

private func snapshot(
    remaining: Int,
    windowDurationMinutes: Int? = 10_080,
    resetsAt: Date? = Date(timeIntervalSince1970: 1_000)
) -> CodexUsageSnapshot {
    CodexUsageSnapshot(
        usedPercent: 100 - remaining,
        windowDurationMinutes: windowDurationMinutes,
        resetsAt: resetsAt
    )
}

let resetSignalDetectorTests = [
    TestCase(name: "reset detector stays silent on first plus observation") {
        var detector = ResetSignalDetector()
        let event = detector.observe(
            snapshot(remaining: 95),
            at: Date(timeIntervalSince1970: 10),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        try expect(event == nil, "first observation must only establish a baseline")
        try expect(detector.lastSnapshot != nil, "baseline should be recorded")
    },
    TestCase(name: "reset detector fires on low-to-high with window advance") {
        var detector = ResetSignalDetector()
        _ = detector.observe(
            snapshot(remaining: 10, resetsAt: Date(timeIntervalSince1970: 1_000)),
            at: Date(timeIntervalSince1970: 60),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        let event = detector.observe(
            snapshot(remaining: 90, resetsAt: Date(timeIntervalSince1970: 2_000)),
            at: Date(timeIntervalSince1970: 120),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        try expect(event?.source == .localConfirmed, "refill after exhaustion should fire localConfirmed")
        try expect(event?.remainingPercent == 90, "event should carry the refilled remaining percent")
        try expect(event?.effectiveAt == Date(timeIntervalSince1970: 2_000), "event should carry the new resetsAt")
    },
    TestCase(name: "reset detector ignores high-to-high transitions") {
        var detector = ResetSignalDetector()
        _ = detector.observe(
            snapshot(remaining: 85, resetsAt: Date(timeIntervalSince1970: 1_000)),
            at: Date(timeIntervalSince1970: 60),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        let event = detector.observe(
            snapshot(remaining: 90, resetsAt: Date(timeIntervalSince1970: 2_000)),
            at: Date(timeIntervalSince1970: 120),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        try expect(event == nil, "refill without prior exhaustion must not fire")
    },
    TestCase(name: "reset detector rejects refill when window did not advance") {
        var detector = ResetSignalDetector()
        let window = Date(timeIntervalSince1970: 1_000)
        _ = detector.observe(
            snapshot(remaining: 10, resetsAt: window),
            at: Date(timeIntervalSince1970: 60),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        let event = detector.observe(
            snapshot(remaining: 95, resetsAt: window),
            at: Date(timeIntervalSince1970: 120),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        try expect(event == nil, "same window must not fire even if remaining jumped")
    },
    TestCase(name: "reset detector dedups within the same window") {
        var detector = ResetSignalDetector()
        _ = detector.observe(
            snapshot(remaining: 10, resetsAt: Date(timeIntervalSince1970: 1_000)),
            at: Date(timeIntervalSince1970: 60),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        let nextWindow = Date(timeIntervalSince1970: 2_000)
        let first = detector.observe(
            snapshot(remaining: 90, resetsAt: nextWindow),
            at: Date(timeIntervalSince1970: 120),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        let second = detector.observe(
            snapshot(remaining: 95, resetsAt: nextWindow),
            at: Date(timeIntervalSince1970: 180),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        try expect(first?.source == .localConfirmed, "first observation of the window should fire")
        try expect(second == nil, "same window must not fire twice")
    },
    TestCase(name: "reset detector uses minimum jump when resetsAt is absent") {
        var detector = ResetSignalDetector()
        _ = detector.observe(
            snapshot(remaining: 10, resetsAt: nil),
            at: Date(timeIntervalSince1970: 60),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        let event = detector.observe(
            snapshot(remaining: 80, resetsAt: nil),
            at: Date(timeIntervalSince1970: 120),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        try expect(event?.source == .localConfirmed, "large jump should fire even without resetsAt")
    },
    TestCase(name: "reset detector rejects small blip when resetsAt is absent") {
        var detector = ResetSignalDetector()
        _ = detector.observe(
            snapshot(remaining: 15, resetsAt: nil),
            at: Date(timeIntervalSince1970: 60),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        let event = detector.observe(
            snapshot(remaining: 40, resetsAt: nil),
            at: Date(timeIntervalSince1970: 120),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        try expect(event == nil, "jump below minimumJump must not fire")
    },
    TestCase(name: "reset detector ignores observations while on relay") {
        var detector = ResetSignalDetector()
        _ = detector.observe(
            snapshot(remaining: 10, resetsAt: Date(timeIntervalSince1970: 1_000)),
            at: Date(timeIntervalSince1970: 60),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        let relayEvent = detector.observe(
            snapshot(remaining: 95, resetsAt: Date(timeIntervalSince1970: 9_999)),
            at: Date(timeIntervalSince1970: 120),
            accountContext: .relayLocal,
            thresholds: defaultThresholds
        )
        try expect(relayEvent == nil, "relay context must never fire locally")
        try expect(detector.lastSnapshot?.remainingPercent == 10,
                   "relay observations must not pollute the plus baseline")
    },
    TestCase(name: "reset detector catches refill after returning from relay") {
        var detector = ResetSignalDetector()
        _ = detector.observe(
            snapshot(remaining: 10, resetsAt: Date(timeIntervalSince1970: 1_000)),
            at: Date(timeIntervalSince1970: 60),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        // 切到中转站一段时间，本机基线保持耗尽状态。
        _ = detector.observe(
            snapshot(remaining: 95, resetsAt: Date(timeIntervalSince1970: 9_999)),
            at: Date(timeIntervalSince1970: 120),
            accountContext: .relayLocal,
            thresholds: defaultThresholds
        )
        // 切回 PLUS，额度已满 → 应触发。
        let event = detector.observe(
            snapshot(remaining: 90, resetsAt: Date(timeIntervalSince1970: 2_000)),
            at: Date(timeIntervalSince1970: 180),
            accountContext: .plusLocal,
            thresholds: defaultThresholds
        )
        try expect(event?.source == .localConfirmed,
                   "returning to plus with refilled quota should fire")
    },
    TestCase(name: "reset detector bounds dedup history") {
        var detector = ResetSignalDetector(maximumHistoryCount: 2)
        _ = detector.observe(snapshot(remaining: 10), at: Date(timeIntervalSince1970: 1), accountContext: .plusLocal, thresholds: defaultThresholds)
        _ = detector.observe(snapshot(remaining: 95, resetsAt: Date(timeIntervalSince1970: 2)), at: Date(timeIntervalSince1970: 2), accountContext: .plusLocal, thresholds: defaultThresholds)
        _ = detector.observe(snapshot(remaining: 10, resetsAt: Date(timeIntervalSince1970: 2)), at: Date(timeIntervalSince1970: 3), accountContext: .plusLocal, thresholds: defaultThresholds)
        _ = detector.observe(snapshot(remaining: 95, resetsAt: Date(timeIntervalSince1970: 3)), at: Date(timeIntervalSince1970: 4), accountContext: .plusLocal, thresholds: defaultThresholds)
        _ = detector.observe(snapshot(remaining: 10, resetsAt: Date(timeIntervalSince1970: 3)), at: Date(timeIntervalSince1970: 5), accountContext: .plusLocal, thresholds: defaultThresholds)
        _ = detector.observe(snapshot(remaining: 95, resetsAt: Date(timeIntervalSince1970: 4)), at: Date(timeIntervalSince1970: 6), accountContext: .plusLocal, thresholds: defaultThresholds)

        try expect(detector.seenResetIDs.count <= 2, "dedup history should remain bounded")
    }
]
