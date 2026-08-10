import Foundation
import ThreadBeaconCore

private final class TestClock: @unchecked Sendable {
    var t: Date
    init(_ t: Date) { self.t = t }
}

private final class TestForecastFeed: @unchecked Sendable {
    var events: [ResetForecastEvent] = []
}

private func usage(remaining: Int, window: Int = 10_080, resetsAt: Date? = nil) -> CodexUsageSnapshot {
    CodexUsageSnapshot(usedPercent: 100 - remaining, windowDurationMinutes: window, resetsAt: resetsAt)
}

private func tempLogURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("reset-store-\(UUID().uuidString).json")
}

@MainActor
private func makeStore(
    clock: TestClock,
    url: URL,
    forecast: @escaping @Sendable (Date, TimeInterval, Double) async throws -> [ResetForecastEvent] = { _, _, _ in [] }
) -> ResetSignalStore {
    ResetSignalStore(
        settings: ResetSignalSettings(),
        logStore: ResetEventLogStore(fileURL: url),
        fetchForecast: forecast,
        now: { clock.t },
        forecastInterval: 0
    )
}

let resetSignalStoreTests = [
    TestCase(name: "reset store surfaces local confirmed refill as visible bell") {
        try await MainActor.run {
            let clock = TestClock(Date(timeIntervalSince1970: 1_000))
            let url = tempLogURL()
            let store = makeStore(clock: clock, url: url)

            store.observeUsage(usage(remaining: 10, resetsAt: Date(timeIntervalSince1970: 1_000)))
            store.observeUsage(usage(remaining: 90, resetsAt: Date(timeIntervalSince1970: 2_000)))

            try expect(store.accountContext == .plusLocal, "weekly window should classify as plus")
            try expect(store.displayState.isBellVisible, "refill should make the bell visible")
            if case .localConfirmed(let event) = store.displayState {
                try expect(event.remainingPercent == 90, "event should carry refilled remaining percent")
            } else {
                throw TestFailure(description: "expected localConfirmed display state")
            }
            try? FileManager.default.removeItem(at: url)
        }
    },
    TestCase(name: "reset store falls back to external forecast while on relay") {
        let clock = TestClock(Date(timeIntervalSince1970: 1_000))
        let url = tempLogURL()
        let forecast: @Sendable (Date, TimeInterval, Double) async throws -> [ResetForecastEvent] = { now, _, _ in
            [ResetForecastEvent(pubDate: now, title: "I have reset usage limits", link: "x", resetSignalStrength: nil, category: nil)]
        }
        let store = await MainActor.run {
            let store = makeStore(clock: clock, url: url, forecast: forecast)
            store.observeUsage(usage(remaining: 90, window: 1_440, resetsAt: Date(timeIntervalSince1970: 2_000)))
            return store
        }
        await store.refreshForecast()
        try await MainActor.run {
            try expect(store.accountContext == .relayLocal, "non-weekly window should classify as relay")
            try expect(store.displayState.isBellVisible, "external forecast should ring the bell on relay")
            if case .externalOnly = store.displayState {
                // expected
            } else {
                throw TestFailure(description: "expected externalOnly display state")
            }
            try? FileManager.default.removeItem(at: url)
        }
    },
    TestCase(name: "reset store degrades silently when forecast fails") {
        let clock = TestClock(Date(timeIntervalSince1970: 1_000))
        let url = tempLogURL()
        let forecast: @Sendable (Date, TimeInterval, Double) async throws -> [ResetForecastEvent] = { _, _, _ in
            throw ResetForecastError.invalidResponse
        }
        let store = await MainActor.run { makeStore(clock: clock, url: url, forecast: forecast) }
        await store.refreshForecast()
        try await MainActor.run {
            try expect(store.displayState == .hidden, "forecast failure must not crash or show the bell")
            try? FileManager.default.removeItem(at: url)
        }
    },
    TestCase(name: "reset store hides the bell after lookback expires") {
        try await MainActor.run {
            let clock = TestClock(Date(timeIntervalSince1970: 1_000))
            let url = tempLogURL()
            let store = makeStore(clock: clock, url: url)
            store.observeUsage(usage(remaining: 10, resetsAt: Date(timeIntervalSince1970: 1_000)))
            store.observeUsage(usage(remaining: 90, resetsAt: Date(timeIntervalSince1970: 2_000)))
            try expect(store.displayState.isBellVisible, "bell should be visible right after refill")

            clock.t = Date(timeIntervalSince1970: 1_000).addingTimeInterval(25 * 3600)
            store.observeUsage(usage(remaining: 90, resetsAt: Date(timeIntervalSince1970: 2_000)))
            try expect(store.displayState == .hidden, "bell should auto-hide after lookback expires")
            try? FileManager.default.removeItem(at: url)
        }
    },
    TestCase(name: "reset store supports manual dismiss") {
        try await MainActor.run {
            let clock = TestClock(Date(timeIntervalSince1970: 1_000))
            let url = tempLogURL()
            let store = makeStore(clock: clock, url: url)
            store.observeUsage(usage(remaining: 10, resetsAt: Date(timeIntervalSince1970: 1_000)))
            store.observeUsage(usage(remaining: 90, resetsAt: Date(timeIntervalSince1970: 2_000)))
            try expect(store.displayState.isBellVisible, "bell should be visible before dismiss")

            store.dismiss()
            try expect(store.displayState == .hidden, "dismiss should hide the bell")
            try? FileManager.default.removeItem(at: url)
        }
    },
    TestCase(name: "reset store suppresses a dismissed forecast until a newer event arrives") {
        let clock = TestClock(Date(timeIntervalSince1970: 1_000))
        let url = tempLogURL()
        let feed = TestForecastFeed()
        let first = ResetForecastEvent(
            pubDate: Date(timeIntervalSince1970: 900),
            title: "first forecast",
            link: "first",
            resetSignalStrength: nil,
            category: nil
        )
        let newer = ResetForecastEvent(
            pubDate: Date(timeIntervalSince1970: 950),
            title: "newer forecast",
            link: "newer",
            resetSignalStrength: nil,
            category: nil
        )
        feed.events = [first]
        let forecast: @Sendable (Date, TimeInterval, Double) async throws -> [ResetForecastEvent] = { _, _, _ in
            feed.events
        }
        let store = await MainActor.run {
            let store = makeStore(clock: clock, url: url, forecast: forecast)
            store.observeUsage(usage(remaining: 90, window: 1_440, resetsAt: Date(timeIntervalSince1970: 2_000)))
            return store
        }

        await store.refreshForecast()
        try await MainActor.run {
            try expect(store.displayState.event?.occurredAt == first.pubDate,
                       "first unacknowledged forecast should be displayed")
            store.dismiss()
        }

        await store.refreshForecast()
        try await MainActor.run {
            try expect(store.displayState == .hidden,
                       "the same dismissed forecast must not reappear on the next poll")
        }

        let reloaded = await MainActor.run {
            let reloaded = makeStore(clock: clock, url: url, forecast: forecast)
            reloaded.observeUsage(usage(remaining: 90, window: 1_440, resetsAt: Date(timeIntervalSince1970: 2_000)))
            return reloaded
        }
        await reloaded.refreshForecast()
        try await MainActor.run {
            try expect(reloaded.displayState == .hidden,
                       "the dismissed forecast must stay hidden after the app restarts")
        }

        feed.events = [newer, first]
        await reloaded.refreshForecast()
        try await MainActor.run {
            try expect(reloaded.displayState.event?.occurredAt == newer.pubDate,
                       "a forecast published after the dismissed one should be displayed")
            try? FileManager.default.removeItem(at: url)
        }
    },
    TestCase(name: "reset store prefers local confirmation over an older forecast") {
        let clock = TestClock(Date(timeIntervalSince1970: 1_000))
        let url = tempLogURL()
        let forecast: @Sendable (Date, TimeInterval, Double) async throws -> [ResetForecastEvent] = { _, _, _ in
            [ResetForecastEvent(
                pubDate: Date(timeIntervalSince1970: 500),
                title: "old forecast reset",
                link: "old",
                resetSignalStrength: nil,
                category: nil
            )]
        }
        let store = await MainActor.run {
            let store = makeStore(clock: clock, url: url, forecast: forecast)
            store.observeUsage(usage(remaining: 10, resetsAt: Date(timeIntervalSince1970: 1_000)))
            store.observeUsage(usage(remaining: 90, resetsAt: Date(timeIntervalSince1970: 2_000)))
            return store
        }
        await store.refreshForecast()
        try await MainActor.run {
            if case .localConfirmed = store.displayState {
                // expected：本机确诊不应被更旧的外部预报覆盖
            } else {
                throw TestFailure(description: "local confirmation should win over older forecast")
            }
            try? FileManager.default.removeItem(at: url)
        }
    }
]
