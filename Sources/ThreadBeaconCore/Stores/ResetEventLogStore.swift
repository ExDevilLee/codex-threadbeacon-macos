import Combine
import Foundation

/// 重置事件历史日志（仿 `AutoRecoveryLogStore`）。
///
/// 落盘到 `~/Library/Application Support/ThreadBeacon/reset-signal-log.json`，
/// 上限 200 条。启动时用它回填 detector 的去重集合，避免重启后对同一窗口重复响铃。
@MainActor
public final class ResetEventLogStore: ObservableObject {
    nonisolated public static let maximumEntries = 200
    nonisolated public static let dedupCapacity = 256

    @Published public private(set) var entries: [ResetSignalEvent] = []

    private let fileURL: URL

    public init(fileURL: URL = ResetEventLogStore.defaultFileURL) {
        self.fileURL = fileURL
        load()
    }

    @discardableResult
    public func record(_ event: ResetSignalEvent) -> ResetSignalEvent {
        entries.insert(event, at: 0)
        persist()
        return event
    }

    public func clear() {
        entries.removeAll()
        persist()
    }

    /// 最近事件 ID，用于回填 detector 去重集合。
    public var recentEventIDs: [String] {
        Array(entries.prefix(Self.dedupCapacity).map(\.id))
    }

    nonisolated public static var defaultFileURL: URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ThreadBeacon", isDirectory: true)
        return directory.appendingPathComponent("reset-signal-log.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([ResetSignalEvent].self, from: data) else {
            return
        }
        entries = Array(decoded.prefix(Self.maximumEntries))
    }

    private func persist() {
        entries = Array(entries.prefix(Self.maximumEntries))
        guard let data = try? JSONEncoder().encode(entries) else { return }
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
