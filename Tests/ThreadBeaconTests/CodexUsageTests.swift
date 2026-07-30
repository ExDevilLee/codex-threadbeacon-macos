import Foundation
import ThreadBeaconCore

let codexUsageTests = [
    TestCase(name: "usage snapshot converts used percent to remaining percent") {
        let snapshot = CodexUsageSnapshot(usedPercent: 1, windowDurationMinutes: 10_080, resetsAt: nil)
        try expect(snapshot.remainingPercent == 99, "1 percent used should display 99 percent remaining")
        try expect(snapshot.windowDurationMinutes == 10_080, "window duration should be retained")
    },
    TestCase(name: "usage snapshot clamps invalid server percentages") {
        try expect(
            CodexUsageSnapshot(usedPercent: -10, windowDurationMinutes: nil, resetsAt: nil).remainingPercent == 100,
            "negative usage must not exceed 100 percent remaining"
        )
        try expect(
            CodexUsageSnapshot(usedPercent: 120, windowDurationMinutes: nil, resetsAt: nil).remainingPercent == 0,
            "over-limit usage must not display a negative value"
        )
    },
    TestCase(name: "usage store clears stale value after a failed refresh") {
        let store = await MainActor.run {
            CodexUsageStore(readUsage: { CodexUsageSnapshot(usedPercent: 25, windowDurationMinutes: nil, resetsAt: nil) })
        }
        await store.refresh()
        try await MainActor.run {
            try expect(store.snapshot?.remainingPercent == 75, "successful read should publish a snapshot")
        }

        let failingStore = await MainActor.run {
            CodexUsageStore(readUsage: { throw CodexUsageError.unavailable })
        }
        await failingStore.refresh()
        try await MainActor.run {
            try expect(failingStore.snapshot == nil, "failed read must fail closed")
        }
    }
]
