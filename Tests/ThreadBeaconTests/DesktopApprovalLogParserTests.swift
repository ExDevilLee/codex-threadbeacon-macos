import Foundation
import ThreadBeaconCore

let desktopApprovalLogParserTests = [
    TestCase(name: "desktop approval parser exposes an unresolved command approval") {
        let events = DesktopApprovalLogParser().events(
            from: [
                "2026-07-29T06:56:49.647Z info [electron-message-handler] "
                    + "[desktop-notifications] show approval "
                    + "conversationId=thread-a kind=commandExecution "
                    + "rendererWebContentsId=1 requestId=7"
            ],
            processID: "process-a"
        )

        let pending = DesktopApprovalLogParser().pendingApprovals(from: events)

        try expect(pending["thread-a"]?.requestID == "7", "unresolved approval should remain pending")
        try expect(
            pending["thread-a"]?.requestedAt == Date(timeIntervalSince1970: 1_785_308_209.647),
            "approval should retain its request time"
        )
    },
    TestCase(name: "desktop approval parser clears an accepted approval") {
        let parser = DesktopApprovalLogParser()
        let events = parser.events(
            from: [
                "2026-07-29T06:11:17.889Z info [electron-message-handler] "
                    + "[desktop-notifications] show approval "
                    + "conversationId=thread-a kind=commandExecution "
                    + "rendererWebContentsId=1 requestId=1",
                "2026-07-29T06:12:29.858Z info [electron-message-handler] "
                    + "Sending server response id=1 "
                    + "method=item/commandExecution/requestApproval "
                    + "rendererWebContentsId=1 response={\"decision\":\"accept\"}"
            ],
            processID: "process-a"
        )

        try expect(parser.pendingApprovals(from: events).isEmpty, "approval response should close the request")
    },
    TestCase(name: "desktop approval parser isolates equal request IDs from different processes") {
        let parser = DesktopApprovalLogParser()
        let oldProcess = parser.events(
            from: [
                "2026-07-29T06:11:17.889Z info [electron-message-handler] "
                    + "[desktop-notifications] show approval "
                    + "conversationId=old-thread kind=commandExecution "
                    + "rendererWebContentsId=1 requestId=1"
            ],
            processID: "old-process"
        )
        let currentProcess = parser.events(
            from: [
                "2026-07-29T07:11:17.889Z info [electron-message-handler] "
                    + "[desktop-notifications] show approval "
                    + "conversationId=current-thread kind=commandExecution "
                    + "rendererWebContentsId=1 requestId=1",
                "2026-07-29T07:12:29.858Z info [electron-message-handler] "
                    + "Sending server response id=1 "
                    + "method=item/commandExecution/requestApproval "
                    + "rendererWebContentsId=1 response={\"decision\":\"decline\"}"
            ],
            processID: "current-process"
        )

        let pending = parser.pendingApprovals(from: oldProcess + currentProcess)

        try expect(pending["old-thread"] != nil, "another process response must not close an old request")
        try expect(pending["current-thread"] == nil, "same-process response should close its request")
    },
    TestCase(name: "desktop approval parser pairs events across files in one process") {
        let parser = DesktopApprovalLogParser()
        let firstFile = parser.events(
            from: [
                "2026-07-28T23:59:59.900Z info [electron-message-handler] "
                    + "[desktop-notifications] show approval "
                    + "conversationId=thread-a kind=commandExecution "
                    + "rendererWebContentsId=2 requestId=9"
            ],
            processID: "same-process"
        )
        let secondFile = parser.events(
            from: [
                "2026-07-29T00:00:03.100Z info [electron-message-handler] "
                    + "Sending server response id=9 "
                    + "method=item/commandExecution/requestApproval "
                    + "rendererWebContentsId=2 response={\"decision\":\"accept\"}"
            ],
            processID: "same-process"
        )

        try expect(
            parser.pendingApprovals(from: secondFile + firstFile).isEmpty,
            "timestamp ordering should pair approval events across log files"
        )
    },
    TestCase(name: "desktop approval parser ignores unrelated log content") {
        let events = DesktopApprovalLogParser().events(
            from: [
                "2026-07-29T06:56:49.647Z info command=/bin/rm private-content",
                "2026-07-29T06:56:50.647Z info show notification kind=permission"
            ],
            processID: "process-a"
        )

        try expect(events.isEmpty, "only explicit approval lifecycle lines should be retained")
    }
]
