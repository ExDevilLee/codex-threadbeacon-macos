import Foundation
import ThreadBeaconCore

private func event(_ iso: String, strength: Int?, title: String = "t") -> ResetForecastEvent {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let date = formatter.date(from: iso) ?? Date.distantPast
    return ResetForecastEvent(pubDate: date, title: title, link: nil, resetSignalStrength: strength, category: nil)
}

let resetForecastServiceTests = [
    TestCase(name: "forecast select keeps recent strong and nil-strength events, drops weak and old") {
        let now = event("2026-08-04T04:00:00.000Z", strength: nil).pubDate
        let events = [
            event("2026-08-01T03:00:00.000Z", strength: 100, title: "old"),      // 超出 24h
            event("2026-08-04T03:00:00.000Z", strength: 80, title: "strong"),    // 保留
            event("2026-08-04T02:00:00.000Z", strength: 20, title: "weak"),      // 分数不足
            event("2026-08-04T01:00:00.000Z", strength: nil, title: "confirmed") // 无分数（已确认）保留
        ]
        let selected = ResetForecastService.select(events, now: now, lookbackSeconds: 86_400, scoreThreshold: 0.5)
        try expect(selected.map(\.title) == ["strong", "confirmed"],
                   "select should keep only recent strong or confirmed events, newest first")
    },
    TestCase(name: "forecast select returns empty for no candidates") {
        let now = event("2026-08-04T04:00:00.000Z", strength: nil).pubDate
        let selected = ResetForecastService.select([], now: now, lookbackSeconds: 86_400, scoreThreshold: 0.5)
        try expect(selected.isEmpty, "empty input should select nothing")
    },
    TestCase(name: "forecast decode parses fractional ISO8601 and merges reset sources") {
        let json = """
        {
          "resetEvents": [
            {"pubDate":"2026-08-01T03:32:37.000Z","title":"I have reset usage limits","link":"https://x.com/1","tweetAssessment":{"category":"reset_completed","resetSignalStrength":100}},
            {"pubDate":"2026-08-04T01:00:00.000Z","title":"noise","link":"https://x.com/2","tweetAssessment":{"category":"none","resetSignalStrength":0}}
          ],
          "tiboSignal": {
            "completedResetAnnouncements": [
              {"pubDate":"2026-07-21T16:47:15.000Z","title":"10M new usage reset","link":"https://x.com/3"}
            ],
            "resetAnnouncements": []
          }
        }
        """.data(using: .utf8)!
        let decoded = try ResetForecastService.decode(data: json)
        try expect(decoded.count == 3, "decode should merge resetEvents and completed announcements")
        try expect(decoded.contains(where: { $0.title == "I have reset usage limits" }),
                   "fractional-second pubDate should parse without failure")
        try expect(decoded.contains(where: { $0.resetSignalStrength == 0 }),
                   "low-strength posts should still decode (filtering happens in select)")
    },
    TestCase(name: "forecast decode fails closed on garbage") {
        do {
            _ = try ResetForecastService.decode(data: Data("not json".utf8))
            throw TestFailure(description: "garbage should not decode")
        } catch ResetForecastError.decodeFailed {
            // expected
        }
    }
]
