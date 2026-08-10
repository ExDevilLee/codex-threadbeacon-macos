import Combine
import Foundation

/// 重置事件历史日志（仿 `AutoRecoveryLogStore`）。
///
/// 落盘到 `~/Library/Application Support/ThreadBeacon/reset-signal-log.json`，
/// 上限 200 条。启动时用它回填 detector 的去重集合，并保存外部预报的已确认水位，
/// 避免重启后再次提示用户已经确认过的预报。
@MainActor
public final class ResetEventLogStore: ObservableObject {
    nonisolated public static let maximumEntries = 200
    nonisolated public static let dedupCapacity = 256

    @Published public private(set) var entries: [ResetSignalEvent] = []
    @Published public private(set) var acknowledgedExternalForecastAt: Date?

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
        acknowledgedExternalForecastAt = nil
        persist()
    }

    /// 确认一条外部预报。水位只前进，确保旧预报不会在后续轮询或重启后再次显示。
    public func acknowledgeExternalForecast(at publishedAt: Date) {
        guard acknowledgedExternalForecastAt.map({ publishedAt > $0 }) ?? true else { return }
        acknowledgedExternalForecastAt = publishedAt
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
        guard let data = try? Data(contentsOf: fileURL) else { return }
        if let state = try? JSONDecoder().decode(PersistedState.self, from: data) {
            entries = Array(state.entries.prefix(Self.maximumEntries))
            acknowledgedExternalForecastAt = state.acknowledgedExternalForecastAt
            return
        }
        // v0.1.14 之前只落盘数组；保留兼容读取，避免升级后丢失本机重置信号历史。
        if let legacyEntries = try? JSONDecoder().decode([ResetSignalEvent].self, from: data) {
            entries = Array(legacyEntries.prefix(Self.maximumEntries))
        }
    }

    private func persist() {
        entries = Array(entries.prefix(Self.maximumEntries))
        guard let data = try? JSONEncoder().encode(PersistedState(
            entries: entries,
            acknowledgedExternalForecastAt: acknowledgedExternalForecastAt
        )) else { return }
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    private struct PersistedState: Codable {
        let entries: [ResetSignalEvent]
        let acknowledgedExternalForecastAt: Date?
    }
}
