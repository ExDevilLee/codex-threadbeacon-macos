import Foundation
import ThreadBeaconCore

let desktopApprovalLogRepositoryTests = [
    TestCase(name: "desktop approval repository reads only the newest Codex process") {
        let root = try makeTemporaryApprovalLogRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let oldLog = root.appendingPathComponent(
            "codex-desktop-11111111-1111-1111-1111-111111111111-100-t0-i1-000001-0.log"
        )
        let currentLog = root.appendingPathComponent(
            "codex-desktop-22222222-2222-2222-2222-222222222222-200-t0-i1-000002-0.log"
        )
        try approvalRequestLine(threadID: "old-thread", requestID: 1, hour: 6).write(
            to: oldLog,
            atomically: true,
            encoding: .utf8
        )
        try approvalRequestLine(threadID: "current-thread", requestID: 1, hour: 7).write(
            to: currentLog,
            atomically: true,
            encoding: .utf8
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 100)],
            ofItemAtPath: oldLog.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 200)],
            ofItemAtPath: currentLog.path
        )

        let approvals = try DesktopApprovalLogRepository(logRootURL: root)
            .loadPendingApprovals(threadIDs: ["old-thread", "current-thread"])

        try expect(approvals["old-thread"] == nil, "a stopped Codex process must not leave stale approval")
        try expect(approvals["current-thread"] != nil, "the newest Codex process should be observed")
    },
    TestCase(name: "desktop approval repository incrementally closes an approval") {
        let root = try makeTemporaryApprovalLogRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let log = root.appendingPathComponent(
            "codex-desktop-33333333-3333-3333-3333-333333333333-300-t0-i1-000003-0.log"
        )
        try approvalRequestLine(threadID: "thread-a", requestID: 7, hour: 8).write(
            to: log,
            atomically: true,
            encoding: .utf8
        )
        let repository = DesktopApprovalLogRepository(logRootURL: root)

        let first = try repository.loadPendingApprovals(threadIDs: ["thread-a"])
        try appendApprovalResponse(requestID: 7, hour: 8, to: log)
        let second = try repository.loadPendingApprovals(threadIDs: ["thread-a"])

        try expect(first["thread-a"] != nil, "first read should expose the pending approval")
        try expect(second["thread-a"] == nil, "an appended response should close cached approval state")
    },
    TestCase(name: "desktop approval repository pairs current process logs across directories") {
        let root = try makeTemporaryApprovalLogRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let firstDay = root.appendingPathComponent("2026/07/28", isDirectory: true)
        let secondDay = root.appendingPathComponent("2026/07/29", isDirectory: true)
        try FileManager.default.createDirectory(at: firstDay, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secondDay, withIntermediateDirectories: true)
        let namePrefix = "codex-desktop-44444444-4444-4444-4444-444444444444-400-t0-i1-"
        let firstLog = firstDay.appendingPathComponent(namePrefix + "230000-0.log")
        let secondLog = secondDay.appendingPathComponent(namePrefix + "000000-0.log")
        let firstDayRequest = approvalRequestLine(threadID: "thread-a", requestID: 9, hour: 23)
            .replacingOccurrences(of: "2026-07-29", with: "2026-07-28")
        try firstDayRequest.write(
            to: firstLog,
            atomically: true,
            encoding: .utf8
        )
        try approvalResponseLine(requestID: 9, hour: 0).write(
            to: secondLog,
            atomically: true,
            encoding: .utf8
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 300)],
            ofItemAtPath: firstLog.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 400)],
            ofItemAtPath: secondLog.path
        )

        let approvals = try DesktopApprovalLogRepository(logRootURL: root)
            .loadPendingApprovals(threadIDs: ["thread-a"])

        try expect(approvals.isEmpty, "same-process response should pair across daily log files")
    },
    TestCase(name: "desktop approval repository filters unrequested task IDs") {
        let root = try makeTemporaryApprovalLogRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let log = root.appendingPathComponent(
            "codex-desktop-55555555-5555-5555-5555-555555555555-500-t0-i1-000005-0.log"
        )
        try (
            approvalRequestLine(threadID: "thread-a", requestID: 1, hour: 9)
                + approvalRequestLine(threadID: "thread-b", requestID: 2, hour: 9)
        ).write(to: log, atomically: true, encoding: .utf8)

        let approvals = try DesktopApprovalLogRepository(logRootURL: root)
            .loadPendingApprovals(threadIDs: ["thread-b"])

        try expect(Array(approvals.keys) == ["thread-b"], "only visible active tasks should be returned")
    },
    TestCase(name: "desktop approval repository treats a missing log root as no pending approvals") {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)

        let approvals = try DesktopApprovalLogRepository(logRootURL: missing)
            .loadPendingApprovals(threadIDs: ["thread-a"])

        try expect(approvals.isEmpty, "Codex CLI-only use should not fail when desktop logs are absent")
    },
    TestCase(name: "desktop approval repository ignores symbolic link log files") {
        let root = try makeTemporaryApprovalLogRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: outside) }
        try approvalRequestLine(threadID: "thread-a", requestID: 1, hour: 10).write(
            to: outside,
            atomically: true,
            encoding: .utf8
        )
        let link = root.appendingPathComponent(
            "codex-desktop-66666666-6666-6666-6666-666666666666-600-t0-i1-000006-0.log"
        )
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        let approvals = try DesktopApprovalLogRepository(logRootURL: root)
            .loadPendingApprovals(threadIDs: ["thread-a"])

        try expect(approvals.isEmpty, "desktop log discovery must not follow symbolic links")
    }
]

private func makeTemporaryApprovalLogRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

private func approvalRequestLine(threadID: String, requestID: Int, hour: Int) -> String {
    "2026-07-29T\(String(format: "%02d", hour)):00:00.000Z info [electron-message-handler] "
        + "[desktop-notifications] show approval "
        + "conversationId=\(threadID) kind=commandExecution "
        + "rendererWebContentsId=1 requestId=\(requestID)\n"
}

private func approvalResponseLine(requestID: Int, hour: Int) -> String {
    "2026-07-29T\(String(format: "%02d", hour)):00:01.000Z info [electron-message-handler] "
        + "Sending server response id=\(requestID) "
        + "method=item/commandExecution/requestApproval "
        + "rendererWebContentsId=1 response={\"decision\":\"accept\"}\n"
}

private func appendApprovalResponse(requestID: Int, hour: Int, to url: URL) throws {
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(approvalResponseLine(requestID: requestID, hour: hour).utf8))
}
