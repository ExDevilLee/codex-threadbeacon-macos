import Foundation
import ThreadBeaconCore
import libzstd

private let failedTurn = """
{"timestamp":"2026-12-21T00:00:00Z","type":"turn_context","payload":{"model":"fixture"}}
{"timestamp":"2026-12-21T00:00:01Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100,"cached_input_tokens":52,"output_tokens":30,"reasoning_output_tokens":7,"total_tokens":130}}}}
{"timestamp":"2026-12-21T00:00:02Z","type":"event_msg","payload":{"type":"turn_complete","error":{"message":"fixture"}}}
"""
private let completed = #"{"timestamp":"2026-12-21T00:00:03Z","type":"event_msg","payload":{"type":"task_complete"}}"#

let compressedRolloutTests = [
    TestCase(name: "compressed sibling restores metadata without writing plaintext and yields to JSONL") {
        let fixture = try ArchiveFixture()
        defer { fixture.remove() }
        let parser = RolloutTailParser()
        try compress(failedTurn).write(to: fixture.archive)
        let restored = try parser.parse(fileURL: fixture.plain)
        try expect(restored.status == .error && restored.model == "fixture", "missing archived error")
        try expect(restored.tokenUsage?.totalTokens == 130, "missing archived tokens")
        try expect(!FileManager.default.fileExists(atPath: fixture.plain.path), "must not extract to disk")
        try Data(completed.utf8).write(to: fixture.plain)
        let active = try parser.parse(fileURL: fixture.plain)
        try expect(active.status == .justCompleted, "live JSONL must take priority over cached archive")
    },
    TestCase(name: "explicit zstd path rejects partial frames and invalidates replaced archives") {
        let fixture = try ArchiveFixture()
        defer { fixture.remove() }
        let parser = RolloutTailParser()
        let frame = try compress(completed)
        try frame.write(to: fixture.archive)
        let original = try parser.parse(fileURL: fixture.archive)
        try expect(original.status == .justCompleted, "direct compressed path should decode")
        for invalid in [Data(), Data("invalid".utf8), frame.dropLast(), frame + frame.dropLast()] {
            try invalid.write(to: fixture.archive, options: .atomic)
            try expect((try? parser.parse(fileURL: fixture.archive)) == nil, "invalid stream must fail")
        }
        try compress(failedTurn).write(to: fixture.archive, options: .atomic)
        let replaced = try parser.parse(fileURL: fixture.archive)
        try expect(replaced.status == .error, "replacement must invalidate cached results")
    },
    TestCase(name: "compressed multi-frame history spans tail cutoff and paired events") {
        let fixture = try ArchiveFixture()
        defer { fixture.remove() }
        let prefix = """
        {"timestamp":"2026-12-21T00:00:00Z","type":"compacted"}
        {"timestamp":"2026-12-21T00:00:01Z","type":"event_msg","payload":{"type":"context_compacted"}}
        """
        let filler = String(repeating: "x", count: RolloutTailParser.maximumBytes + 20)
        let frames = try compress(prefix) + compress("\n" + filler + "\n" + completed)
        try frames.write(to: fixture.archive)
        let history = try CompactionHistoryRepository().history(for: fixture.plain)
        let observation = try RolloutTailParser().parse(fileURL: fixture.plain)
        try expect(history.completionCount == 1, "count paired events once beyond the tail")
        try expect(observation.status == .justCompleted, "resume after incomplete first line")
    },
    TestCase(name: "compressed fallback rejects symlinks and cannot confirm a live recovery") {
        let fixture = try ArchiveFixture()
        defer { fixture.remove() }
        let target = fixture.plain.deletingLastPathComponent().appendingPathComponent("other.zst")
        try compress(completed).write(to: target)
        try FileManager.default.createSymbolicLink(at: fixture.archive, withDestinationURL: target)
        let parser = RolloutTailParser()
        try expect((try? parser.parse(fileURL: fixture.plain)) == nil, "must not follow a compressed symlink")
        try FileManager.default.removeItem(at: fixture.archive)
        let recovery = """
        {"timestamp":"2026-12-21T00:00:00Z","type":"event_msg","payload":{"type":"user_message","message":"fixture"}}
        {"timestamp":"2026-12-21T00:00:01Z","type":"event_msg","payload":{"type":"task_started"}}
        """
        try compress(recovery).write(to: fixture.archive)
        let checkpoint = RolloutRecoveryCheckpointParser(expectedUserMessage: "fixture")
        try expect((try? checkpoint.parse(fileURL: fixture.plain)) == nil, "archives cannot confirm a send")
        let observation = try parser.parse(fileURL: fixture.plain)
        try expect(observation.latestTaskStartedAt != nil, "status reader should still see archived events")
    },
    TestCase(name: "archived favorite health distinguishes compressed and missing rollouts") {
        let fixture = try ArchiveFixture()
        defer { fixture.remove() }
        try compress(failedTurn).write(to: fixture.archive)
        let parser = RolloutTailParser()
        let records = ["saved", "missing"].map { id in
            let path = id == "saved" ? fixture.plain.path : fixture.plain.path + ".missing.jsonl"
            return ThreadRecord(id: id, title: id, rolloutPath: path, updatedAt: Date(), isArchived: true)
        }
        let history = CompactionHistoryRepository(parser: parser)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in [] },
            loadFavoriteRecords: { _ in records },
            loadCompactionHistory: { try history.history(for: $0) },
            observe: { try parser.parse(fileURL: $0) }
        )
        let result = try await loader.loadResult(
            limit: 2, includedThreadIDs: [], favoriteThreadIDs: ["saved", "missing"], expandedThreadIDs: []
        )
        try expect(result.health.rolloutSuccessCount == 1 && result.health.rolloutFailureCount == 1, "only missing should degrade")
        let row = result.snapshots.first { $0.id == "saved" }
        try expect(row?.status == .idle && row?.isArchived == true && row?.tokenUsage?.totalTokens == 130, "archived details")
        try expect(row?.completionEventAt == nil && row?.serviceIncident == nil, "archive must stay inactive")
    }
]

private struct ArchiveFixture {
    let plain: URL
    var archive: URL { plain.appendingPathExtension("zst") }

    init() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        plain = directory.appendingPathComponent("rollout.jsonl")
    }

    func remove() {
        try? FileManager.default.removeItem(at: plain.deletingLastPathComponent())
    }
}

private func compress(_ text: String) throws -> Data {
    let input = Data(text.utf8)
    var output = Data(count: ZSTD_compressBound(input.count))
    let size = output.withUnsafeMutableBytes { dst in
        input.withUnsafeBytes { src in
            ZSTD_compress(dst.baseAddress, dst.count, src.baseAddress, src.count, 1)
        }
    }
    guard ZSTD_isError(size) == 0 else { throw TestFailure(description: "zstd fixture compression failed") }
    return output.prefix(size)
}
