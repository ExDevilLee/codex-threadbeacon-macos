import Foundation
import ThreadBeaconCore

private func makeEvent(_ id: String, second: TimeInterval) -> ResetSignalEvent {
    ResetSignalEvent(
        id: id,
        occurredAt: Date(timeIntervalSince1970: second),
        source: .localConfirmed,
        effectiveAt: nil,
        remainingPercent: 90
    )
}

let resetEventLogStoreTests = [
    TestCase(name: "reset log persists events and reloads them") {
        try await MainActor.run {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("reset-log-\(UUID().uuidString).json")
            let store = ResetEventLogStore(fileURL: url)
            store.record(makeEvent("reset:w1", second: 100))

            try expect(store.entries.count == 1, "recorded event should be in memory")
            try expect(store.recentEventIDs == ["reset:w1"], "recent ids should expose the recorded id")

            let reloaded = ResetEventLogStore(fileURL: url)
            try expect(reloaded.entries.count == 1, "event should persist across instances")
            try expect(reloaded.entries.first?.id == "reset:w1", "persisted event should keep its id")

            try? FileManager.default.removeItem(at: url)
        }
    },
    TestCase(name: "reset log keeps only the newest bounded entries") {
        try await MainActor.run {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("reset-log-\(UUID().uuidString).json")
            let store = ResetEventLogStore(fileURL: url)
            for index in 0..<(ResetEventLogStore.maximumEntries + 20) {
                store.record(makeEvent("reset:w\(index)", second: TimeInterval(index)))
            }

            try expect(store.entries.count == ResetEventLogStore.maximumEntries,
                       "log should cap at maximumEntries")
            try expect(store.entries.first?.id == "reset:w\(ResetEventLogStore.maximumEntries + 19)",
                       "newest entry should be kept first after capping")

            let reloaded = ResetEventLogStore(fileURL: url)
            try expect(reloaded.entries.count == ResetEventLogStore.maximumEntries,
                       "capping should be reflected on reload")

            try? FileManager.default.removeItem(at: url)
        }
    },
    TestCase(name: "reset log clears on demand") {
        try await MainActor.run {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("reset-log-\(UUID().uuidString).json")
            let store = ResetEventLogStore(fileURL: url)
            store.record(makeEvent("reset:w1", second: 1))
            store.clear()

            try expect(store.entries.isEmpty, "clear should empty the in-memory entries")
            try expect(ResetEventLogStore(fileURL: url).entries.isEmpty,
                       "clear should also empty the persisted file")

            try? FileManager.default.removeItem(at: url)
        }
    },
    TestCase(name: "reset log persists the acknowledged external forecast watermark") {
        try await MainActor.run {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("reset-log-\(UUID().uuidString).json")
            let publishedAt = Date(timeIntervalSince1970: 123)
            let store = ResetEventLogStore(fileURL: url)
            store.acknowledgeExternalForecast(at: publishedAt)

            let reloaded = ResetEventLogStore(fileURL: url)
            try expect(reloaded.acknowledgedExternalForecastAt == publishedAt,
                       "acknowledged forecast watermark should persist across instances")

            try? FileManager.default.removeItem(at: url)
        }
    },
    TestCase(name: "reset log reads legacy event arrays") {
        try await MainActor.run {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("reset-log-\(UUID().uuidString).json")
            let legacy = [makeEvent("reset:w1", second: 100)]
            try JSONEncoder().encode(legacy).write(to: url)

            let store = ResetEventLogStore(fileURL: url)
            try expect(store.entries.first?.id == "reset:w1",
                       "legacy event-array history should remain readable after the schema upgrade")
            try expect(store.acknowledgedExternalForecastAt == nil,
                       "legacy histories should have no external forecast watermark")

            try? FileManager.default.removeItem(at: url)
        }
    }
]
