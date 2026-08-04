import Foundation

/// 从 willcodexquotareset.com `/api/forecast` 解析出的一条外部重置预报事件。
///
/// 这是账号无关的"全局 Tibo 重置"信号，作为本机检测的兜底：当 Lee 处于中转站、
/// 本机 rateLimits 不再反映 PLUS 时，外部预报仍能提示"可能已重置"。
public struct ResetForecastEvent: Equatable, Sendable {
    public let pubDate: Date
    public let title: String
    public let link: String?
    /// 推文判定的重置信号强度（0-100）。`completedResetAnnouncements` 通常无此字段 → nil。
    public let resetSignalStrength: Int?
    public let category: String?

    public init(pubDate: Date, title: String, link: String?, resetSignalStrength: Int?, category: String?) {
        self.pubDate = pubDate
        self.title = title
        self.link = link
        self.resetSignalStrength = resetSignalStrength
        self.category = category
    }
}

public enum ResetForecastError: Error, Equatable, Sendable {
    case invalidResponse
    case httpStatus(Int)
    case decodeFailed
}

/// 拉取外部重置预报的 HTTP 客户端。仿 `GitHubReleaseClient`：
/// injectable `URLSession`/`endpoint`、typed error、网络与纯解析分离（`select` 可无网单测）。
public struct ResetForecastService: Sendable {
    public static let defaultEndpoint = URL(string: "https://www.willcodexquotareset.com/api/forecast")!

    private let session: URLSession
    private let endpoint: URL

    public init(session: URLSession = .shared, endpoint: URL = Self.defaultEndpoint) {
        self.session = session
        self.endpoint = endpoint
    }

    /// 拉取并返回 lookback 内、分数达标的外部重置事件（按时间倒序）。失败时 throw，由 store 兜底。
    public func recentEvents(
        now: Date,
        lookbackSeconds: TimeInterval,
        scoreThreshold: Double
    ) async throws -> [ResetForecastEvent] {
        var request = URLRequest(url: endpoint)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ThreadBeacon/ResetSignal", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ResetForecastError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw ResetForecastError.httpStatus(httpResponse.statusCode)
        }

        let events = try Self.decode(data: data)
        return Self.select(events, now: now, lookbackSeconds: lookbackSeconds, scoreThreshold: scoreThreshold)
    }

    /// 纯筛选：lookback 内 + 分数达标（无分数的"已确认重置"事件总是保留）。按时间倒序。
    public static func select(
        _ events: [ResetForecastEvent],
        now: Date,
        lookbackSeconds: TimeInterval,
        scoreThreshold: Double
    ) -> [ResetForecastEvent] {
        let cutoff = now.addingTimeInterval(-lookbackSeconds)
        return events
            .filter { $0.pubDate >= cutoff }
            .filter { event in
                guard let strength = event.resetSignalStrength else { return true }
                return Double(strength) / 100.0 >= scoreThreshold
            }
            .sorted { $0.pubDate > $1.pubDate }
    }

    /// 解码 `/api/forecast`，合并 resetEvents 与 tiboSignal 下的已确认/重置公告。
    public static func decode(data: Data) throws -> [ResetForecastEvent] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601WithFractionalSeconds
        let payload: ForecastPayload
        do {
            payload = try decoder.decode(ForecastPayload.self, from: data)
        } catch {
            throw ResetForecastError.decodeFailed
        }

        var collected: [ResetForecastEvent] = []
        for post in payload.resetEvents ?? [] {
            if let event = post.event() { collected.append(event) }
        }
        let tibo = payload.tiboSignal
        for post in tibo?.completedResetAnnouncements ?? [] {
            if let event = post.event() { collected.append(event) }
        }
        for post in tibo?.resetAnnouncements ?? [] {
            if let event = post.event() { collected.append(event) }
        }

        // 按 link 去重，保留首个（resetEvents 通常信息更全）。
        var seen = Set<String>()
        return collected.filter { event in
            let key = event.link ?? (event.title + String(Int(event.pubDate.timeIntervalSince1970)))
            return seen.insert(key).inserted
        }
    }
}

private struct ForecastPayload: Decodable {
    let resetEvents: [ForecastPost]?
    let tiboSignal: TiboSignal?

    struct TiboSignal: Decodable {
        let completedResetAnnouncements: [ForecastPost]?
        let resetAnnouncements: [ForecastPost]?
    }
}

private struct ForecastPost: Decodable {
    let pubDate: Date?
    let title: String?
    let link: String?
    let tweetAssessment: Assessment?

    struct Assessment: Decodable {
        let category: String?
        let resetSignalStrength: Int?
    }

    func event() -> ResetForecastEvent? {
        guard let pubDate, let title, !title.isEmpty else { return nil }
        return ResetForecastEvent(
            pubDate: pubDate,
            title: title,
            link: link,
            resetSignalStrength: tweetAssessment?.resetSignalStrength,
            category: tweetAssessment?.category
        )
    }
}

extension JSONDecoder.DateDecodingStrategy {
    /// 同时兼容带与不带毫秒的 ISO8601（预报里的 pubDate 形如 `2026-08-01T03:32:37.000Z`）。
    static var iso8601WithFractionalSeconds: JSONDecoder.DateDecodingStrategy {
        .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            for formatter in [Self.fractionalFormatter, Self.plainFormatter] {
                if let date = formatter.date(from: raw) { return date }
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "unrecognized ISO8601 date: \(raw)"
            )
        }
    }

    private static nonisolated(unsafe) let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static nonisolated(unsafe) let plainFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}
