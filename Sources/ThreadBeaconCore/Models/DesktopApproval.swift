import Foundation

public struct DesktopApproval: Equatable, Sendable {
    public let threadID: String
    public let requestID: String
    public let kind: String
    public let requestedAt: Date

    public init(
        threadID: String,
        requestID: String,
        kind: String,
        requestedAt: Date
    ) {
        self.threadID = threadID
        self.requestID = requestID
        self.kind = kind
        self.requestedAt = requestedAt
    }
}

public struct DesktopApprovalLogEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case requested(threadID: String, approvalKind: String)
        case resolved
    }

    public let processID: String
    public let rendererID: String
    public let requestID: String
    public let occurredAt: Date
    public let kind: Kind

    public init(
        processID: String,
        rendererID: String,
        requestID: String,
        occurredAt: Date,
        kind: Kind
    ) {
        self.processID = processID
        self.rendererID = rendererID
        self.requestID = requestID
        self.occurredAt = occurredAt
        self.kind = kind
    }
}
