import Foundation

public struct DesktopApprovalLogParser: Sendable {
    public init() {}

    public func events(
        from lines: [String],
        processID: String
    ) -> [DesktopApprovalLogEvent] {
        lines.compactMap { event(from: $0, processID: processID) }
    }

    public func pendingApprovals(
        from events: [DesktopApprovalLogEvent]
    ) -> [String: DesktopApproval] {
        var requests: [RequestKey: DesktopApproval] = [:]

        for event in events.sorted(by: eventPrecedes) {
            let key = RequestKey(
                processID: event.processID,
                rendererID: event.rendererID,
                requestID: event.requestID
            )
            switch event.kind {
            case let .requested(threadID, approvalKind):
                requests[key] = DesktopApproval(
                    threadID: threadID,
                    requestID: event.requestID,
                    kind: approvalKind,
                    requestedAt: event.occurredAt
                )
            case .resolved:
                requests.removeValue(forKey: key)
            }
        }

        var latestByThread: [String: DesktopApproval] = [:]
        for request in requests.values {
            if let current = latestByThread[request.threadID],
               current.requestedAt >= request.requestedAt {
                continue
            }
            latestByThread[request.threadID] = request
        }
        return latestByThread
    }

    func event(
        from line: String,
        processID: String
    ) -> DesktopApprovalLogEvent? {
        let isRequest = line.contains("[desktop-notifications] show approval")
        let isResponse = line.contains("Sending server response")
            && line.contains("method=item/")
            && line.contains("/requestApproval")
        guard isRequest || isResponse,
              let occurredAt = timestamp(in: line),
              let rendererID = field("rendererWebContentsId", in: line) else {
            return nil
        }

        if isRequest,
           let threadID = field("conversationId", in: line),
           let approvalKind = field("kind", in: line),
           let requestID = field("requestId", in: line) {
            return DesktopApprovalLogEvent(
                processID: processID,
                rendererID: rendererID,
                requestID: requestID,
                occurredAt: occurredAt,
                kind: .requested(threadID: threadID, approvalKind: approvalKind)
            )
        }

        if isResponse,
           let requestID = field("id", in: line) {
            return DesktopApprovalLogEvent(
                processID: processID,
                rendererID: rendererID,
                requestID: requestID,
                occurredAt: occurredAt,
                kind: .resolved
            )
        }

        return nil
    }

    private func eventPrecedes(
        _ lhs: DesktopApprovalLogEvent,
        _ rhs: DesktopApprovalLogEvent
    ) -> Bool {
        if lhs.occurredAt != rhs.occurredAt {
            return lhs.occurredAt < rhs.occurredAt
        }
        return switch (lhs.kind, rhs.kind) {
        case (.requested, .resolved): true
        case (.resolved, .requested): false
        default: lhs.requestID < rhs.requestID
        }
    }

    private func field(_ name: String, in line: String) -> String? {
        let marker = "\(name)="
        guard let start = line.range(of: marker)?.upperBound else {
            return nil
        }
        let suffix = line[start...]
        let end = suffix.firstIndex(where: { $0 == " " || $0 == "\t" }) ?? suffix.endIndex
        let value = suffix[..<end]
        return value.isEmpty ? nil : String(value)
    }

    private func timestamp(in line: String) -> Date? {
        guard let token = line.split(separator: " ", maxSplits: 1).first else {
            return nil
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: String(token))
    }
}

private struct RequestKey: Hashable {
    let processID: String
    let rendererID: String
    let requestID: String
}
