import ThreadBeaconCore
import Foundation

let threadStatusLoaderTests = [
    TestCase(name: "loader merges fallbacks and sorts status snapshots") {
        let now = Date(timeIntervalSince1970: 1_000)
        let records = [
            ThreadRecord(id: "missing", title: "Missing rollout", rolloutPath: "/tmp/missing", updatedAt: now),
            ThreadRecord(id: "idle", title: "Idle", rolloutPath: "/tmp/idle", updatedAt: now),
            ThreadRecord(id: "completed", title: "Completed", rolloutPath: "/tmp/completed", updatedAt: now),
            ThreadRecord(id: "running", title: "Running", rolloutPath: "/tmp/running", updatedAt: now)
        ]
        let observations = [
            "/tmp/running": RolloutObservation(
                status: .running,
                statusChangedAt: now.addingTimeInterval(-10),
                latestEventAt: now.addingTimeInterval(-5)
            ),
            "/tmp/completed": RolloutObservation(
                status: .justCompleted,
                statusChangedAt: now.addingTimeInterval(-30),
                latestEventAt: now.addingTimeInterval(-30)
            ),
            "/tmp/idle": RolloutObservation(
                status: .justCompleted,
                statusChangedAt: now.addingTimeInterval(-120),
                latestEventAt: now.addingTimeInterval(-120)
            )
        ]
        let loader = ThreadStatusLoader(
            loadRecords: { _ in records },
            observe: { url in
                guard let observation = observations[url.path] else {
                    throw TestFailure(description: "missing rollout")
                }
                return observation
            },
            now: { now },
            completedRetention: 60
        )

        let snapshots = try await loader.load(limit: 8)

        try expect(
            snapshots.map(\.status) == [.running, .justCompleted, .idle, .unknown],
            "snapshots should use status priority and completed retention"
        )
        try expect(snapshots.last?.title == "Missing rollout", "missing rollout should remain visible")
    },
    TestCase(name: "loader sorts equal statuses by latest event then id") {
        let now = Date(timeIntervalSince1970: 2_000)
        let records = [
            ThreadRecord(id: "b", title: "B", rolloutPath: "/tmp/b", updatedAt: now),
            ThreadRecord(id: "a", title: "A", rolloutPath: "/tmp/a", updatedAt: now)
        ]
        let loader = ThreadStatusLoader(
            loadRecords: { _ in records },
            observe: { url in
                RolloutObservation(
                    status: .running,
                    statusChangedAt: now,
                    latestEventAt: url.path == "/tmp/a" ? now : now.addingTimeInterval(-1)
                )
            },
            now: { now }
        )

        let snapshots = try await loader.load(limit: 8)

        try expect(snapshots.map(\.id) == ["a", "b"], "newer event should sort first")
    },
    TestCase(name: "loader accepts a per-refresh completed retention override") {
        let now = Date(timeIntervalSince1970: 2_500)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "completed",
                    title: "Completed",
                    rolloutPath: "/tmp/completed-retention",
                    updatedAt: now
                )]
            },
            observe: { _ in
                RolloutObservation(
                    status: .justCompleted,
                    statusChangedAt: now.addingTimeInterval(-120),
                    latestEventAt: now.addingTimeInterval(-120)
                )
            },
            now: { now },
            completedRetention: 60
        )

        let result = try await loader.loadResult(
            limit: 8,
            includedThreadIDs: [],
            favoriteThreadIDs: [],
            expandedThreadIDs: [],
            completedRetention: 300
        )

        try expect(
            result.snapshots.first?.status == .justCompleted,
            "a five-minute override should retain a completion from two minutes ago"
        )
    },
    TestCase(name: "loader downgrades stale unresolved turn to unknown") {
        let now = Date(timeIntervalSince1970: 3_000)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "stale",
                    title: "Stale turn",
                    rolloutPath: "/tmp/stale",
                    updatedAt: now.addingTimeInterval(-180)
                )]
            },
            observe: { _ in
                RolloutObservation(
                    status: .running,
                    statusChangedAt: now.addingTimeInterval(-300),
                    latestEventAt: now.addingTimeInterval(-180)
                )
            },
            now: { now }
        )

        let snapshots = try await loader.load(limit: 8)

        try expect(snapshots.first?.status == .unknown, "stale running evidence should expire")
    },
    TestCase(name: "loader prefers renamed title over original SQLite title") {
        let now = Date(timeIntervalSince1970: 4_000)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "thread-a",
                    title: "Original long prompt",
                    rolloutPath: "/tmp/thread-a",
                    updatedAt: now
                )]
            },
            loadTitleOverrides: { ["thread-a": "Renamed sample task"] },
            observe: { _ in RolloutObservation(status: .idle, statusChangedAt: now) },
            now: { now }
        )

        let snapshots = try await loader.load(limit: 8)

        try expect(snapshots.first?.title == "Renamed sample task", "renamed title should override SQLite title")
    },
    TestCase(name: "loader retains rollout token details") {
        let now = Date(timeIntervalSince1970: 5_000)
        let cumulative = TokenUsage(
            inputTokens: 800,
            cachedInputTokens: 400,
            outputTokens: 200,
            reasoningOutputTokens: 50,
            totalTokens: 1_000
        )
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "with-details",
                    title: "With details",
                    rolloutPath: "/tmp/details",
                    updatedAt: now,
                    tokensUsed: 999
                )]
            },
            observe: { _ in
                RolloutObservation(
                    tokenUsage: TokenUsageSnapshot(
                        totalTokens: 1_000,
                        cumulative: cumulative,
                        currentTurn: nil,
                        updatedAt: now
                    )
                )
            },
            now: { now }
        )

        let snapshots = try await loader.load(limit: 8)

        try expect(
            snapshots.first?.tokenUsage?.cumulative?.outputTokens == 200,
            "loader should retain rollout token details"
        )
        try expect(snapshots.first?.tokenUsage?.totalTokens == 1_000, "rollout total should win over fallback")
    },
    TestCase(name: "loader prefers SQLite model metadata and fills missing values from rollout") {
        let now = Date(timeIntervalSince1970: 5_250)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "with-model",
                    title: "With model",
                    rolloutPath: "/tmp/model",
                    updatedAt: now,
                    model: "sqlite-model"
                )]
            },
            observe: { _ in
                RolloutObservation(
                    model: "rollout-model",
                    reasoningEffort: "xhigh"
                )
            },
            now: { now }
        )

        let snapshot = try await loader.load(limit: 8).first

        try expect(snapshot?.model == "sqlite-model", "SQLite should remain the primary model source")
        try expect(snapshot?.reasoningEffort == "xhigh", "rollout should fill missing reasoning effort")
    },
    TestCase(name: "loader retains rollout completion event") {
        let now = Date(timeIntervalSince1970: 5_500)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "completed",
                    title: "Completed",
                    rolloutPath: "/tmp/completed",
                    updatedAt: now
                )]
            },
            observe: { _ in
                RolloutObservation(completionEventAt: now)
            },
            now: { now }
        )

        let snapshots = try await loader.load(limit: 8)

        try expect(snapshots.first?.completionEventAt == now, "loader should pass completion evidence to snapshot")
    },
    TestCase(name: "loader falls back to SQLite token total") {
        let now = Date(timeIntervalSince1970: 6_000)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "fallback",
                    title: "Fallback",
                    rolloutPath: "/tmp/fallback",
                    updatedAt: now,
                    tokensUsed: 42_000
                )]
            },
            observe: { _ in RolloutObservation() },
            now: { now }
        )

        let snapshots = try await loader.load(limit: 8)
        let snapshot = snapshots.first

        try expect(
            snapshot?.tokenUsage?.totalTokens == 42_000,
            "SQLite total should remain available when rollout details are missing"
        )
        try expect(
            snapshot?.tokenUsage?.cumulative == nil,
            "fallback total must not invent breakdown fields"
        )
    },
    TestCase(name: "loader retains direct subagent count") {
        let now = Date(timeIntervalSince1970: 6_500)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "parent",
                    title: "Parent",
                    rolloutPath: "/tmp/parent",
                    updatedAt: now,
                    subagentCount: 3
                )]
            },
            observe: { _ in RolloutObservation() },
            now: { now }
        )

        let snapshots = try await loader.load(limit: 8)

        try expect(
            snapshots.first?.subagentCount == 3,
            "loader should pass direct child count to snapshots"
        )
    },
    TestCase(name: "loader counts active subagents while parent is collapsed") {
        let now = Date(timeIntervalSince1970: 6_800)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "parent",
                    title: "Parent",
                    rolloutPath: "/tmp/parent",
                    updatedAt: now,
                    subagentCount: 27
                )]
            },
            loadActiveSubagentCandidates: { parentIDs, cutoff in
                try expect(parentIDs == ["parent"], "visible parents should request candidates")
                try expect(
                    cutoff == now.addingTimeInterval(-120),
                    "candidate cutoff should match running freshness"
                )
                return [
                    "parent": [
                        SubagentActivityCandidate(
                            id: "running-a",
                            parentID: "parent",
                            rolloutPath: "/tmp/running-a",
                            updatedAt: now
                        ),
                        SubagentActivityCandidate(
                            id: "running-b",
                            parentID: "parent",
                            rolloutPath: "/tmp/running-b",
                            updatedAt: now
                        ),
                        SubagentActivityCandidate(
                            id: "completed",
                            parentID: "parent",
                            rolloutPath: "/tmp/completed",
                            updatedAt: now
                        )
                    ]
                ]
            },
            observe: { url in
                if url.lastPathComponent == "completed" {
                    return RolloutObservation(
                        status: .justCompleted,
                        statusChangedAt: now,
                        latestEventAt: now
                    )
                }
                if url.lastPathComponent.hasPrefix("running-") {
                    return RolloutObservation(
                        status: .running,
                        statusChangedAt: now,
                        latestEventAt: now
                    )
                }
                return RolloutObservation(status: .idle, statusChangedAt: now)
            },
            now: { now }
        )

        let snapshots = try await loader.load(limit: 8)

        try expect(snapshots.first?.activeSubagentCount == 2, "two running children should be active")
        try expect(snapshots.first?.subagents.isEmpty == true, "collapsed parent should not load details")
    },
    TestCase(name: "loader excludes stale running subagent from active count") {
        let now = Date(timeIntervalSince1970: 6_900)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "parent",
                    title: "Parent",
                    rolloutPath: "/tmp/parent",
                    updatedAt: now,
                    subagentCount: 1
                )]
            },
            loadActiveSubagentCandidates: { _, _ in
                [
                    "parent": [
                        SubagentActivityCandidate(
                            id: "stale",
                            parentID: "parent",
                            rolloutPath: "/tmp/stale",
                            updatedAt: now
                        )
                    ]
                ]
            },
            observe: { url in
                url.path == "/tmp/stale"
                    ? RolloutObservation(
                        status: .running,
                        statusChangedAt: now.addingTimeInterval(-121),
                        latestEventAt: now.addingTimeInterval(-121)
                    )
                    : RolloutObservation(status: .idle, statusChangedAt: now)
            },
            now: { now },
            runningFreshness: 120
        )

        let snapshots = try await loader.load(limit: 8)

        try expect(snapshots.first?.activeSubagentCount == 0, "stale running child should be unknown")
    },
    TestCase(name: "loader caps active subagent count at direct total") {
        let now = Date(timeIntervalSince1970: 6_950)
        let candidates = ["first", "second"].map { id in
            SubagentActivityCandidate(
                id: id,
                parentID: "parent",
                rolloutPath: "/tmp/\(id)",
                updatedAt: now
            )
        }
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "parent",
                    title: "Parent",
                    rolloutPath: "/tmp/parent",
                    updatedAt: now,
                    subagentCount: 1
                )]
            },
            loadActiveSubagentCandidates: { _, _ in ["parent": candidates] },
            observe: { url in
                url.path == "/tmp/parent"
                    ? RolloutObservation(status: .idle, statusChangedAt: now)
                    : RolloutObservation(status: .running, statusChangedAt: now, latestEventAt: now)
            },
            now: { now }
        )

        let snapshots = try await loader.load(limit: 8)

        try expect(snapshots.first?.activeSubagentCount == 1, "active count must not exceed total")
    },
    TestCase(name: "loader reuses active observation for expanded subagent") {
        let now = Date(timeIntervalSince1970: 6_975)
        let observations = StringIntCounter()
        let child = SubagentRecord(
            id: "child",
            parentID: "parent",
            title: "Child",
            rolloutPath: "/tmp/child",
            updatedAt: now
        )
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "parent",
                    title: "Parent",
                    rolloutPath: "/tmp/parent",
                    updatedAt: now,
                    subagentCount: 1
                )]
            },
            loadSubagentRecords: { _ in ["parent": [child]] },
            loadActiveSubagentCandidates: { _, _ in
                [
                    "parent": [
                        SubagentActivityCandidate(
                            id: child.id,
                            parentID: child.parentID,
                            rolloutPath: child.rolloutPath,
                            updatedAt: child.updatedAt
                        )
                    ]
                ]
            },
            observe: { url in
                observations.increment(url.path)
                return url.path == child.rolloutPath
                    ? RolloutObservation(status: .running, statusChangedAt: now, latestEventAt: now)
                    : RolloutObservation(status: .idle, statusChangedAt: now)
            },
            now: { now }
        )

        let snapshots = try await loader.load(limit: 8, expandedThreadIDs: ["parent"])

        try expect(snapshots.first?.activeSubagentCount == 1, "expanded child should remain active")
        try expect(snapshots.first?.subagents.first?.status == .running, "details should share the state")
        try expect(
            observations.value(for: child.rolloutPath) == 1,
            "candidate and expanded detail should parse one rollout once per refresh"
        )
    },
    TestCase(name: "loader only loads and sorts subagents for expanded visible parents") {
        let now = Date(timeIntervalSince1970: 7_000)
        let requestedParents = StringSetBox()
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "parent",
                    title: "Parent",
                    rolloutPath: "/tmp/parent",
                    updatedAt: now,
                    subagentCount: 2
                )]
            },
            loadSubagentRecords: { parentIDs in
                requestedParents.replace(parentIDs)
                return [
                    "parent": [
                        SubagentRecord(
                            id: "idle-child",
                            parentID: "parent",
                            title: "Original child title",
                            rolloutPath: "/tmp/idle-child",
                            updatedAt: now,
                            tokensUsed: 20,
                            agentNickname: "idle-agent",
                            agentRole: "explorer",
                            agentPath: "/root/audit_idle_task",
                            model: "gpt-test",
                            reasoningEffort: "medium"
                        ),
                        SubagentRecord(
                            id: "running-child",
                            parentID: "parent",
                            title: "Running child",
                            rolloutPath: "/tmp/running-child",
                            updatedAt: now,
                            tokensUsed: 30
                        )
                    ]
                ]
            },
            loadTitleOverrides: { ["idle-child": "Renamed child"] },
            observe: { url in
                switch url.path {
                case "/tmp/running-child":
                    RolloutObservation(
                        status: .running,
                        statusChangedAt: now.addingTimeInterval(-10),
                        latestEventAt: now.addingTimeInterval(-5)
                    )
                case "/tmp/idle-child":
                    RolloutObservation(
                        status: .justCompleted,
                        statusChangedAt: now.addingTimeInterval(-120),
                        latestEventAt: now.addingTimeInterval(-120)
                    )
                default:
                    RolloutObservation(status: .idle, statusChangedAt: now)
                }
            },
            now: { now },
            completedRetention: 60
        )

        let snapshots = try await loader.loadResult(
            limit: 8,
            includedThreadIDs: [],
            favoriteThreadIDs: [],
            expandedThreadIDs: ["parent", "not-visible"],
            completedRetention: 300
        ).snapshots
        let subagents = snapshots.first?.subagents ?? []

        try expect(requestedParents.values == ["parent"], "only visible expanded parents should load")
        try expect(
            subagents.map(\.id) == ["running-child", "idle-child"],
            "subagents should use status priority"
        )
        try expect(subagents[1].title == "Renamed child", "subagent rename should override SQLite title")
        try expect(
            subagents[1].status == .justCompleted,
            "subagents should reuse the per-refresh completion retention"
        )
        try expect(subagents[1].agentRole == "explorer", "subagent details should be retained")
        try expect(
            subagents[1].agentPath == "/root/audit_idle_task",
            "subagent task path should reach presentation snapshots"
        )
        try expect(subagents[1].tokenUsage?.totalTokens == 20, "SQLite token fallback should be retained")
    },
    TestCase(name: "loader merges explicitly included threads without duplicates") {
        let now = Date(timeIntervalSince1970: 7_500)
        let requestedIDs = StringSetBox()
        let recent = ThreadRecord(
            id: "recent",
            title: "Recent",
            rolloutPath: "/tmp/recent",
            updatedAt: now
        )
        let included = ThreadRecord(
            id: "included",
            title: "Included",
            rolloutPath: "/tmp/included",
            updatedAt: now.addingTimeInterval(-100)
        )
        let loader = ThreadStatusLoader(
            loadRecords: { _ in [recent] },
            loadIncludedRecords: { ids in
                requestedIDs.replace(ids)
                return [recent, included]
            },
            observe: { _ in
                RolloutObservation(
                    status: .idle,
                    statusChangedAt: now,
                    latestEventAt: now
                )
            },
            now: { now }
        )

        let snapshots = try await loader.load(
            limit: 1,
            includedThreadIDs: ["included", "recent"],
            expandedThreadIDs: []
        )

        try expect(requestedIDs.values == ["included", "recent"], "loader should request included IDs")
        try expect(Set(snapshots.map(\.id)) == ["included", "recent"], "records should merge by ID")
        try expect(snapshots.count == 2, "duplicate recent record should be removed")
    },
    TestCase(name: "loader normalizes archived favorites and suppresses notifications") {
        let now = Date(timeIntervalSince1970: 7_700)
        let requestedFavorites = StringSetBox()
        let requestedActiveParents = StringSetBox()
        let archived = ThreadRecord(
            id: "archived",
            title: "Archived favorite",
            rolloutPath: "/tmp/archived",
            updatedAt: now.addingTimeInterval(-100),
            tokensUsed: 42,
            subagentCount: 1,
            isArchived: true
        )
        let loader = ThreadStatusLoader(
            loadRecords: { _ in [] },
            loadFavoriteRecords: { ids in
                requestedFavorites.replace(ids)
                return [archived]
            },
            loadActiveSubagentCandidates: { parentIDs, _ in
                requestedActiveParents.replace(parentIDs)
                return [
                    "archived": [
                        SubagentActivityCandidate(
                            id: "child",
                            parentID: "archived",
                            rolloutPath: "/tmp/child",
                            updatedAt: now
                        )
                    ]
                ]
            },
            observe: { _ in
                RolloutObservation(
                    status: .running,
                    statusChangedAt: now.addingTimeInterval(-10),
                    latestEventAt: now.addingTimeInterval(-5),
                    completionEventAt: now.addingTimeInterval(-5)
                )
            },
            now: { now }
        )

        let snapshot = try await loader.load(
            limit: 8,
            includedThreadIDs: [],
            favoriteThreadIDs: ["archived"],
            expandedThreadIDs: []
        ).first

        try expect(requestedFavorites.values == ["archived"], "loader should request favorite IDs separately")
        try expect(snapshot?.isArchived == true, "archived flag should reach the UI snapshot")
        try expect(snapshot?.status == .idle, "archived task must not appear to be running")
        try expect(snapshot?.completionEventAt == nil, "archived task must not emit completion evidence")
        try expect(snapshot?.serviceIncident == nil, "archived task must not expose active incidents")
        try expect(snapshot?.tokenUsage?.totalTokens == 42, "archived task should retain token details")
        try expect(requestedActiveParents.values.isEmpty, "archived parent must not request active children")
        try expect(snapshot?.activeSubagentCount == 0, "archived parent must not show active children")
    },
    TestCase(name: "loader lets final service failure override rollout completion") {
        let now = Date(timeIntervalSince1970: 8_000)
        let incident = ServiceIncident(
            episodeID: "turn-failed",
            phase: .failed,
            httpStatusCode: 503,
            retryAttempt: 5,
            retryLimit: 5,
            occurredAt: now.addingTimeInterval(-10)
        )
        let loader = incidentLoader(
            now: now,
            incident: incident,
            observation: RolloutObservation(
                status: .running,
                statusChangedAt: now.addingTimeInterval(-100),
                latestEventAt: now.addingTimeInterval(-9),
                completionEventAt: now.addingTimeInterval(-9),
                latestTaskStartedAt: now.addingTimeInterval(-100)
            )
        )

        let snapshot = try await loader.load(limit: 8).first

        try expect(snapshot?.status == .error, "final service failure should override rollout status")
        try expect(snapshot?.serviceIncident == incident, "failure details should reach the snapshot")
        try expect(snapshot?.completionEventAt == nil, "failure must suppress generic completion evidence")
        try expect(snapshot?.statusChangedAt == incident.occurredAt, "failure time should drive duration")
    },
    TestCase(name: "loader exposes active service retry as warning") {
        let now = Date(timeIntervalSince1970: 9_000)
        let incident = ServiceIncident(
            episodeID: "turn-retrying",
            phase: .retrying,
            httpStatusCode: 429,
            retryAttempt: 3,
            retryLimit: 5,
            occurredAt: now.addingTimeInterval(-5)
        )
        let loader = incidentLoader(
            now: now,
            incident: incident,
            observation: RolloutObservation(
                status: .running,
                statusChangedAt: now.addingTimeInterval(-20),
                latestEventAt: now.addingTimeInterval(-5),
                latestTaskStartedAt: now.addingTimeInterval(-20)
            )
        )

        let snapshot = try await loader.load(limit: 8).first

        try expect(snapshot?.status == .warning, "active retry should use warning status")
        try expect(snapshot?.serviceIncident == incident, "retry details should reach the snapshot")
    },
    TestCase(name: "loader clears old service incident after a newer task starts") {
        let now = Date(timeIntervalSince1970: 10_000)
        let incident = ServiceIncident(
            episodeID: "old-turn",
            phase: .failed,
            httpStatusCode: 503,
            retryAttempt: 5,
            retryLimit: 5,
            occurredAt: now.addingTimeInterval(-30)
        )
        let loader = incidentLoader(
            now: now,
            incident: incident,
            observation: RolloutObservation(
                status: .running,
                statusChangedAt: now.addingTimeInterval(-10),
                latestEventAt: now.addingTimeInterval(-5),
                latestTaskStartedAt: now.addingTimeInterval(-10)
            )
        )

        let snapshot = try await loader.load(limit: 8).first

        try expect(snapshot?.status == .running, "new task_started should restore rollout status")
        try expect(snapshot?.serviceIncident == nil, "old incident details should be cleared")
    },
    TestCase(name: "loader merges compaction history and active phase") {
        let now = Date(timeIntervalSince1970: 10_500)
        let startedAt = now.addingTimeInterval(-12)
        let history = CompactionHistory(
            completionCount: 3,
            lastCompletedAt: now.addingTimeInterval(-60)
        )
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "019f8902-a543-7ab0-8833-81d2ce9f5783",
                    title: "Compacting",
                    rolloutPath: "/tmp/compacting",
                    updatedAt: now
                )]
            },
            loadCompactionHistory: { url in
                try expect(url.path == "/tmp/compacting", "history should use the rollout path")
                return history
            },
            loadCompactionActivity: { sessionID, completionAt, interruptionAt, requestedNow in
                try expect(sessionID == "019f8902-a543-7ab0-8833-81d2ce9f5783", "activity should use task ID")
                try expect(completionAt == now.addingTimeInterval(-60), "history completion should clear stale markers")
                try expect(interruptionAt == now.addingTimeInterval(-90), "interruption should clear stale markers")
                try expect(requestedNow == now, "activity validation should use one refresh time")
                return CompactionActivity(
                    sessionID: sessionID,
                    turnID: "019f8902-a543-7ab0-8833-81d2ce9f5784",
                    trigger: .auto,
                    startedAt: startedAt
                )
            },
            observe: { _ in
                RolloutObservation(
                    status: .justCompleted,
                    statusChangedAt: now.addingTimeInterval(-60),
                    latestEventAt: now.addingTimeInterval(-60),
                    completionEventAt: now.addingTimeInterval(-60),
                    interruptionEventAt: now.addingTimeInterval(-90)
                )
            },
            now: { now }
        )

        let snapshot = try await loader.load(limit: 8).first

        try expect(snapshot?.status == .running, "active compaction should participate as running")
        try expect(snapshot?.statusChangedAt == startedAt, "compaction start should drive duration")
        try expect(snapshot?.compaction.history == history, "history should reach task details")
        try expect(snapshot?.compaction.activity?.trigger == .auto, "active trigger should reach presentation")
        try expect(snapshot?.completionEventAt == nil, "active compaction must suppress stale completion evidence")
    },
    TestCase(name: "loader suppresses live compaction for incidents and archived tasks") {
        let now = Date(timeIntervalSince1970: 10_800)
        let active = CompactionActivity(
            sessionID: "019f8902-a543-7ab0-8833-81d2ce9f5783",
            turnID: "019f8902-a543-7ab0-8833-81d2ce9f5784",
            trigger: .manual,
            startedAt: now.addingTimeInterval(-5)
        )
        let records = [
            ThreadRecord(
                id: active.sessionID,
                title: "Incident",
                rolloutPath: "/tmp/incident-compaction",
                updatedAt: now
            ),
            ThreadRecord(
                id: "019f8902-a543-7ab0-8833-81d2ce9f5785",
                title: "Archived",
                rolloutPath: "/tmp/archived-compaction",
                updatedAt: now,
                isArchived: true
            )
        ]
        let incident = ServiceIncident(
            episodeID: "failed",
            phase: .failed,
            httpStatusCode: 400,
            retryAttempt: nil,
            retryLimit: nil,
            occurredAt: now
        )
        let loader = ThreadStatusLoader(
            loadRecords: { _ in records },
            loadIncidents: { _ in [active.sessionID: incident] },
            loadCompactionHistory: { _ in CompactionHistory(completionCount: 1) },
            loadCompactionActivity: { sessionID, _, _, _ in
                CompactionActivity(
                    sessionID: sessionID,
                    turnID: active.turnID,
                    trigger: active.trigger,
                    startedAt: active.startedAt
                )
            },
            observe: { _ in
                RolloutObservation(
                    status: .running,
                    statusChangedAt: now,
                    latestEventAt: now
                )
            },
            now: { now }
        )

        let snapshots = try await loader.load(limit: 8)
        let incidentSnapshot = snapshots.first { $0.id == active.sessionID }
        let archivedSnapshot = snapshots.first { $0.isArchived }

        try expect(incidentSnapshot?.status == .error, "service failure should override compacting")
        try expect(incidentSnapshot?.compaction.activity == nil, "incident should hide live compaction")
        try expect(incidentSnapshot?.compaction.history.completionCount == 1, "incident keeps history")
        try expect(archivedSnapshot?.status == .idle, "archived task should remain idle")
        try expect(archivedSnapshot?.compaction.activity == nil, "archived task should hide live compaction")
        try expect(archivedSnapshot?.compaction.history.completionCount == 1, "archived task keeps history")
    },
    TestCase(name: "loader exposes a current desktop approval as needs action") {
        let now = Date(timeIntervalSince1970: 10_900)
        let requestedAt = now.addingTimeInterval(-10)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "thread-a",
                    title: "Waiting",
                    rolloutPath: "/tmp/waiting-approval",
                    updatedAt: now
                )]
            },
            loadApprovals: { _ in
                ["thread-a": DesktopApproval(
                    threadID: "thread-a",
                    requestID: "7",
                    kind: "commandExecution",
                    requestedAt: requestedAt
                )]
            },
            observe: { _ in
                RolloutObservation(
                    status: .running,
                    statusChangedAt: now.addingTimeInterval(-60),
                    latestEventAt: now.addingTimeInterval(-10),
                    latestTaskStartedAt: now.addingTimeInterval(-60)
                )
            },
            now: { now }
        )

        let snapshot = try await loader.load(limit: 8).first

        try expect(snapshot?.status == .needsAction, "current approval should override running")
        try expect(snapshot?.statusChangedAt == requestedAt, "approval start should drive status duration")
    },
    TestCase(name: "loader clears a stale approval after a newer task starts") {
        let now = Date(timeIntervalSince1970: 10_950)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "thread-a",
                    title: "Running again",
                    rolloutPath: "/tmp/new-turn-after-approval",
                    updatedAt: now
                )]
            },
            loadApprovals: { _ in
                ["thread-a": DesktopApproval(
                    threadID: "thread-a",
                    requestID: "7",
                    kind: "commandExecution",
                    requestedAt: now.addingTimeInterval(-30)
                )]
            },
            observe: { _ in
                RolloutObservation(
                    status: .running,
                    statusChangedAt: now.addingTimeInterval(-10),
                    latestEventAt: now.addingTimeInterval(-5),
                    latestTaskStartedAt: now.addingTimeInterval(-10)
                )
            },
            now: { now }
        )

        let snapshot = try await loader.load(limit: 8).first

        try expect(snapshot?.status == .running, "new task start should clear stale approval evidence")
    },
    TestCase(name: "loader clears a stale approval after task completion") {
        let now = Date(timeIntervalSince1970: 10_975)
        let completedAt = now.addingTimeInterval(-5)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "thread-a",
                    title: "Completed",
                    rolloutPath: "/tmp/completed-after-approval",
                    updatedAt: now
                )]
            },
            loadApprovals: { _ in
                ["thread-a": DesktopApproval(
                    threadID: "thread-a",
                    requestID: "7",
                    kind: "commandExecution",
                    requestedAt: now.addingTimeInterval(-20)
                )]
            },
            observe: { _ in
                RolloutObservation(
                    status: .justCompleted,
                    statusChangedAt: completedAt,
                    latestEventAt: completedAt,
                    completionEventAt: completedAt,
                    latestTaskStartedAt: now.addingTimeInterval(-60)
                )
            },
            now: { now }
        )

        let snapshot = try await loader.load(limit: 8).first

        try expect(snapshot?.status == .justCompleted, "completion should clear stale approval evidence")
    },
    TestCase(name: "loader lets a newer approval override an older service incident") {
        let now = Date(timeIntervalSince1970: 10_985)
        let requestedAt = now.addingTimeInterval(-5)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "thread-a",
                    title: "Waiting after retry failure",
                    rolloutPath: "/tmp/approval-after-failure",
                    updatedAt: now
                )]
            },
            loadIncidents: { _ in
                ["thread-a": ServiceIncident(
                    episodeID: "failed",
                    phase: .failed,
                    httpStatusCode: 503,
                    retryAttempt: 5,
                    retryLimit: 5,
                    occurredAt: now.addingTimeInterval(-20)
                )]
            },
            loadApprovals: { _ in
                ["thread-a": DesktopApproval(
                    threadID: "thread-a",
                    requestID: "12",
                    kind: "commandExecution",
                    requestedAt: requestedAt
                )]
            },
            observe: { _ in
                RolloutObservation(
                    status: .running,
                    statusChangedAt: now.addingTimeInterval(-60),
                    latestEventAt: requestedAt,
                    latestTaskStartedAt: now.addingTimeInterval(-60)
                )
            },
            now: { now }
        )

        let snapshot = try await loader.load(limit: 8).first

        try expect(snapshot?.status == .needsAction, "newer approval should override an older service incident")
        try expect(snapshot?.statusChangedAt == requestedAt, "newer approval should drive status duration")
    },
    TestCase(name: "loader lets a newer service incident override stale approval") {
        let now = Date(timeIntervalSince1970: 10_990)
        let incident = ServiceIncident(
            episodeID: "failed",
            phase: .failed,
            httpStatusCode: 503,
            retryAttempt: 5,
            retryLimit: 5,
            occurredAt: now.addingTimeInterval(-5)
        )
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "thread-a",
                    title: "Failed",
                    rolloutPath: "/tmp/failed-after-approval",
                    updatedAt: now
                )]
            },
            loadIncidents: { _ in ["thread-a": incident] },
            loadApprovals: { _ in
                ["thread-a": DesktopApproval(
                    threadID: "thread-a",
                    requestID: "7",
                    kind: "commandExecution",
                    requestedAt: now.addingTimeInterval(-20)
                )]
            },
            observe: { _ in
                RolloutObservation(
                    status: .running,
                    statusChangedAt: now.addingTimeInterval(-60),
                    latestEventAt: now.addingTimeInterval(-5),
                    latestTaskStartedAt: now.addingTimeInterval(-60)
                )
            },
            now: { now }
        )

        let snapshot = try await loader.load(limit: 8).first

        try expect(snapshot?.status == .error, "newer service failure should override stale approval")
    },
    TestCase(name: "loader reports optional data source degradation without dropping tasks") {
        let now = Date(timeIntervalSince1970: 11_000)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [ThreadRecord(
                    id: "visible",
                    title: "Original title",
                    rolloutPath: "/tmp/visible",
                    updatedAt: now
                )]
            },
            loadIncidents: { _ in
                throw TestFailure(description: "logs unavailable")
            },
            loadTitleOverrides: {
                throw TestFailure(description: "index unavailable")
            },
            observe: { _ in RolloutObservation(status: .idle, statusChangedAt: now) },
            now: { now }
        )

        let result = try await loader.loadResult(
            limit: 8,
            includedThreadIDs: [],
            favoriteThreadIDs: [],
            expandedThreadIDs: []
        )

        try expect(result.snapshots.first?.title == "Original title", "rename failure should use fallback title")
        try expect(
            result.health.renameIndex == .degraded("Rename 索引不可用，已回退原始标题"),
            "rename failure should be visible"
        )
        try expect(
            result.health.serviceLogs == .degraded("服务异常日志不可用，服务错误状态可能缺失"),
            "log failure should be visible"
        )
        try expect(result.health.overallStatus == .degraded, "optional failures should degrade health")
    },
    TestCase(name: "loader counts successful and failed rollout reads") {
        let now = Date(timeIntervalSince1970: 12_000)
        let loader = ThreadStatusLoader(
            loadRecords: { _ in
                [
                    ThreadRecord(id: "ok", title: "OK", rolloutPath: "/tmp/ok", updatedAt: now),
                    ThreadRecord(id: "failed", title: "Failed", rolloutPath: "/tmp/failed", updatedAt: now)
                ]
            },
            observe: { url in
                guard url.path == "/tmp/ok" else {
                    throw TestFailure(description: "rollout unavailable")
                }
                return RolloutObservation(status: .idle, statusChangedAt: now)
            },
            now: { now }
        )

        let result = try await loader.loadResult(
            limit: 8,
            includedThreadIDs: [],
            favoriteThreadIDs: [],
            expandedThreadIDs: []
        )

        try expect(result.snapshots.count == 2, "rollout failure should not remove the task")
        try expect(result.health.rolloutSuccessCount == 1, "successful rollout reads should be counted")
        try expect(result.health.rolloutFailureCount == 1, "failed rollout reads should be counted")
        try expect(
            result.health.rollout == .degraded("1 个任务的 Rollout 不可用，状态可能回退"),
            "partial rollout failure should degrade health"
        )
    },
    TestCase(name: "loader reports task database failure as unavailable") {
        let loader = ThreadStatusLoader(
            loadRecords: { _ in throw TestFailure(description: "database unavailable") },
            observe: { _ in RolloutObservation() }
        )

        do {
            _ = try await loader.loadResult(
                limit: 8,
                includedThreadIDs: [],
                favoriteThreadIDs: [],
                expandedThreadIDs: []
            )
            throw TestFailure(description: "expected task database failure")
        } catch let error as ThreadStatusLoadFailure {
            try expect(error.health.overallStatus == .unavailable, "core failure should be unavailable")
            try expect(error.health.renameIndex == .notUsed, "later sources should remain not used")
            try expect(error.localizedDescription == "Codex 任务数据库不可用", "error should be sanitized")
        }
    }
]

private func incidentLoader(
    now: Date,
    incident: ServiceIncident,
    observation: RolloutObservation
) -> ThreadStatusLoader {
    ThreadStatusLoader(
        loadRecords: { _ in
            [ThreadRecord(
                id: "parent",
                title: "Parent",
                rolloutPath: "/tmp/parent",
                updatedAt: now
            )]
        },
        loadIncidents: { _ in ["parent": incident] },
        observe: { _ in observation },
        now: { now }
    )
}

private final class StringSetBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Set<String> = []

    var values: Set<String> {
        lock.withLock { storage }
    }

    func replace(_ values: Set<String>) {
        lock.withLock { storage = values }
    }
}

private final class StringIntCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Int] = [:]

    func increment(_ key: String) {
        lock.withLock { storage[key, default: 0] += 1 }
    }

    func value(for key: String) -> Int {
        lock.withLock { storage[key, default: 0] }
    }
}
