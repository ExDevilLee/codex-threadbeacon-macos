import Foundation

public struct ThreadStatusLoader: Sendable {
    private let loadRecords: @Sendable (Int) throws -> [ThreadRecord]
    private let loadIncludedRecords: @Sendable (Set<String>) throws -> [ThreadRecord]
    private let loadFavoriteRecords: @Sendable (Set<String>) throws -> [ThreadRecord]
    private let loadSubagentRecords: @Sendable (Set<String>) throws -> [String: [SubagentRecord]]
    private let loadActiveSubagentCandidates: @Sendable (
        Set<String>,
        Date
    ) throws -> [String: [SubagentActivityCandidate]]
    private let loadIncidents: @Sendable (Set<String>) throws -> [String: ServiceIncident]
    private let loadApprovals: @Sendable (Set<String>) throws -> [String: DesktopApproval]
    private let loadTitleOverrides: @Sendable () throws -> [String: String]
    private let loadCompactionHistory: @Sendable (URL) throws -> CompactionHistory
    private let loadCompactionActivity: @Sendable (
        String,
        Date?,
        Date?,
        Date
    ) throws -> CompactionActivity?
    private let observe: @Sendable (URL) throws -> RolloutObservation
    private let now: @Sendable () -> Date
    private let completedRetention: TimeInterval
    private let runningFreshness: TimeInterval

    public init(
        repository: SQLiteThreadRepository,
        parser: RolloutTailParser = RolloutTailParser(),
        now: @escaping @Sendable () -> Date = Date.init,
        completedRetention: TimeInterval = 60,
        runningFreshness: TimeInterval = 120
    ) {
        let titleRepository = SessionIndexTitleRepository(indexURL: CodexPaths.sessionIndexURL)
        let logRepository = LogEventRepository(databaseURL: CodexPaths.logsDatabaseURL)
        let approvalRepository = DesktopApprovalLogRepository()
        let compactionHistoryRepository = CompactionHistoryRepository()
        let compactionActivityRepository = CompactionActivityRepository()
        self.init(
            loadRecords: { limit in try repository.loadRecent(limit: limit) },
            loadIncludedRecords: { threadIDs in try repository.loadByIDs(Array(threadIDs)) },
            loadFavoriteRecords: { threadIDs in
                try repository.loadByIDsIncludingArchived(Array(threadIDs))
            },
            loadSubagentRecords: { parentIDs in
                try repository.loadDirectSubagents(parentIDs: Array(parentIDs))
            },
            loadActiveSubagentCandidates: { parentIDs, updatedAfter in
                try repository.loadRecentSubagentCandidates(
                    parentIDs: Array(parentIDs),
                    updatedAfter: updatedAfter
                )
            },
            loadIncidents: { threadIDs in
                try logRepository.loadLatestIncidents(threadIDs: threadIDs)
            },
            loadApprovals: { threadIDs in
                try approvalRepository.loadPendingApprovals(threadIDs: threadIDs)
            },
            loadTitleOverrides: { try titleRepository.loadLatestTitles() },
            loadCompactionHistory: { url in
                try compactionHistoryRepository.history(for: url)
            },
            loadCompactionActivity: { sessionID, completionAt, interruptionAt, currentDate in
                compactionActivityRepository.activity(
                    for: sessionID,
                    completionEvidenceAt: completionAt,
                    interruptionEvidenceAt: interruptionAt,
                    now: currentDate
                )
            },
            observe: { url in try parser.parse(fileURL: url) },
            now: now,
            completedRetention: completedRetention,
            runningFreshness: runningFreshness
        )
    }

    public init(
        loadRecords: @escaping @Sendable (Int) throws -> [ThreadRecord],
        loadIncludedRecords: @escaping @Sendable (Set<String>) throws -> [ThreadRecord] = { _ in [] },
        loadFavoriteRecords: @escaping @Sendable (Set<String>) throws -> [ThreadRecord] = { _ in [] },
        loadSubagentRecords: @escaping @Sendable (Set<String>) throws -> [String: [SubagentRecord]] = { _ in [:] },
        loadActiveSubagentCandidates: @escaping @Sendable (
            Set<String>,
            Date
        ) throws -> [String: [SubagentActivityCandidate]] = { _, _ in [:] },
        loadIncidents: @escaping @Sendable (Set<String>) throws -> [String: ServiceIncident] = { _ in [:] },
        loadApprovals: @escaping @Sendable (Set<String>) throws -> [String: DesktopApproval] = { _ in [:] },
        loadTitleOverrides: @escaping @Sendable () throws -> [String: String] = { [:] },
        loadCompactionHistory: @escaping @Sendable (URL) throws -> CompactionHistory = { _ in
            CompactionHistory()
        },
        loadCompactionActivity: @escaping @Sendable (
            String,
            Date?,
            Date?,
            Date
        ) throws -> CompactionActivity? = { _, _, _, _ in nil },
        observe: @escaping @Sendable (URL) throws -> RolloutObservation,
        now: @escaping @Sendable () -> Date = Date.init,
        completedRetention: TimeInterval = 60,
        runningFreshness: TimeInterval = 120
    ) {
        self.loadRecords = loadRecords
        self.loadIncludedRecords = loadIncludedRecords
        self.loadFavoriteRecords = loadFavoriteRecords
        self.loadSubagentRecords = loadSubagentRecords
        self.loadActiveSubagentCandidates = loadActiveSubagentCandidates
        self.loadIncidents = loadIncidents
        self.loadApprovals = loadApprovals
        self.loadTitleOverrides = loadTitleOverrides
        self.loadCompactionHistory = loadCompactionHistory
        self.loadCompactionActivity = loadCompactionActivity
        self.observe = observe
        self.now = now
        self.completedRetention = completedRetention
        self.runningFreshness = runningFreshness
    }

    public func load(limit: Int) async throws -> [ThreadSnapshot] {
        try await load(limit: limit, includedThreadIDs: [], favoriteThreadIDs: [], expandedThreadIDs: [])
    }

    public func load(limit: Int, expandedThreadIDs: Set<String>) async throws -> [ThreadSnapshot] {
        try await load(
            limit: limit,
            includedThreadIDs: [],
            favoriteThreadIDs: [],
            expandedThreadIDs: expandedThreadIDs
        )
    }

    public func load(
        limit: Int,
        includedThreadIDs: Set<String>,
        expandedThreadIDs: Set<String>
    ) async throws -> [ThreadSnapshot] {
        try await load(
            limit: limit,
            includedThreadIDs: includedThreadIDs,
            favoriteThreadIDs: [],
            expandedThreadIDs: expandedThreadIDs
        )
    }

    public func load(
        limit: Int,
        includedThreadIDs: Set<String>,
        favoriteThreadIDs: Set<String>,
        expandedThreadIDs: Set<String>
    ) async throws -> [ThreadSnapshot] {
        try await loadResult(
            limit: limit,
            includedThreadIDs: includedThreadIDs,
            favoriteThreadIDs: favoriteThreadIDs,
            expandedThreadIDs: expandedThreadIDs
        ).snapshots
    }

    public func loadResult(
        limit: Int,
        includedThreadIDs: Set<String>,
        favoriteThreadIDs: Set<String>,
        expandedThreadIDs: Set<String>,
        completedRetention: TimeInterval? = nil
    ) async throws -> ThreadStatusLoadResult {
        let effectiveCompletedRetention = completedRetention ?? self.completedRetention
        let recentRecords: [ThreadRecord]
        let includedRecords: [ThreadRecord]
        let favoriteRecords: [ThreadRecord]
        do {
            recentRecords = try loadRecords(limit)
            includedRecords = includedThreadIDs.isEmpty ? [] : try loadIncludedRecords(includedThreadIDs)
            favoriteRecords = favoriteThreadIDs.isEmpty ? [] : try loadFavoriteRecords(favoriteThreadIDs)
        } catch {
            throw taskDatabaseFailure()
        }

        var recordsByID = Dictionary(uniqueKeysWithValues: recentRecords.map { ($0.id, $0) })
        for record in includedRecords {
            recordsByID[record.id] = record
        }
        for record in favoriteRecords {
            recordsByID[record.id] = record
        }
        let records = Array(recordsByID.values)
        let currentDate = now()
        let visibleThreadIDs = Set(records.map(\.id))
        let activeThreadIDs = Set(records.filter { !$0.isArchived }.map(\.id))
        let requestedParentIDs = expandedThreadIDs.intersection(visibleThreadIDs)
        let subagentRecordsByParent: [String: [SubagentRecord]]
        let activeSubagentCandidatesByParent: [String: [SubagentActivityCandidate]]
        do {
            subagentRecordsByParent = requestedParentIDs.isEmpty
                ? [:]
                : try loadSubagentRecords(requestedParentIDs)
            activeSubagentCandidatesByParent = activeThreadIDs.isEmpty
                ? [:]
                : try loadActiveSubagentCandidates(
                    activeThreadIDs,
                    currentDate.addingTimeInterval(-runningFreshness)
                )
        } catch {
            throw taskDatabaseFailure()
        }

        let titleOverrides: [String: String]
        let renameHealth: DataSourceHealthStatus
        if records.isEmpty {
            titleOverrides = [:]
            renameHealth = .notUsed
        } else {
            do {
                titleOverrides = try loadTitleOverrides()
                renameHealth = .healthy
            } catch {
                titleOverrides = [:]
                renameHealth = .degraded("Rename 索引不可用，已回退原始标题")
            }
        }

        let incidentsByThread: [String: ServiceIncident]
        let incidentLogsUnavailable: Bool
        if activeThreadIDs.isEmpty {
            incidentsByThread = [:]
            incidentLogsUnavailable = false
        } else {
            do {
                incidentsByThread = try loadIncidents(activeThreadIDs)
                incidentLogsUnavailable = false
            } catch {
                incidentsByThread = [:]
                incidentLogsUnavailable = true
            }
        }

        let approvalsByThread: [String: DesktopApproval]
        let approvalLogsUnavailable: Bool
        if activeThreadIDs.isEmpty {
            approvalsByThread = [:]
            approvalLogsUnavailable = false
        } else {
            do {
                approvalsByThread = try loadApprovals(activeThreadIDs)
                approvalLogsUnavailable = false
            } catch {
                approvalsByThread = [:]
                approvalLogsUnavailable = true
            }
        }

        let serviceLogsHealth: DataSourceHealthStatus
        switch (activeThreadIDs.isEmpty, incidentLogsUnavailable, approvalLogsUnavailable) {
        case (true, _, _):
            serviceLogsHealth = .notUsed
        case (_, false, false):
            serviceLogsHealth = .healthy
        case (_, true, false):
            serviceLogsHealth = .degraded("服务异常日志不可用，服务错误状态可能缺失")
        case (_, false, true):
            serviceLogsHealth = .degraded("审批日志不可用，等待审批状态可能缺失")
        case (_, true, true):
            serviceLogsHealth = .degraded("Codex 日志不可用，服务错误和等待审批状态可能缺失")
        }

        var rolloutSuccessCount = 0
        var rolloutFailureCount = 0
        var observationsByPath: [String: RolloutObservation] = [:]
        func readObservation(at path: String) -> RolloutObservation {
            if let observation = observationsByPath[path] {
                return observation
            }
            let observation: RolloutObservation
            do {
                observation = try observe(URL(fileURLWithPath: path))
                rolloutSuccessCount += 1
            } catch {
                observation = RolloutObservation()
                rolloutFailureCount += 1
            }
            observationsByPath[path] = observation
            return observation
        }

        let snapshots = records.map { record in
            let observation = readObservation(at: record.rolloutPath)
            let activeSubagentCount = (activeSubagentCandidatesByParent[record.id] ?? [])
                .reduce(into: 0) { count, candidate in
                    let candidateObservation = readObservation(at: candidate.rolloutPath)
                    let candidateState = displayState(
                        for: candidateObservation,
                        fallbackDate: candidate.updatedAt,
                        currentDate: currentDate,
                        completedRetention: effectiveCompletedRetention
                    )
                    if candidateState.status == .running {
                        count += 1
                    }
                }

            let state = displayState(
                for: observation,
                fallbackDate: record.updatedAt,
                currentDate: currentDate,
                completedRetention: effectiveCompletedRetention
            )
            let incidentCandidate = activeIncident(
                incidentsByThread[record.id],
                observation: observation
            )
            let history = (try? loadCompactionHistory(URL(fileURLWithPath: record.rolloutPath)))
                ?? CompactionHistory()
            let completionEvidenceAt = [observation.completionEventAt, history.lastCompletedAt]
                .compactMap { $0 }
                .max()
            let activity: CompactionActivity?
            if record.isArchived || incidentCandidate != nil {
                activity = nil
            } else {
                activity = (try? loadCompactionActivity(
                    record.id,
                    completionEvidenceAt,
                    observation.interruptionEventAt,
                    currentDate
                )) ?? nil
            }
            let approval = activeApproval(
                approvalsByThread[record.id],
                observation: observation,
                incident: incidentCandidate,
                compactionActivity: activity
            )
            let incident = approval == nil ? incidentCandidate : nil
            let displayedActivity = approval == nil ? activity : nil
            let tokenUsage = tokenUsage(for: observation, fallbackTokens: record.tokensUsed)
            let subagents = (subagentRecordsByParent[record.id] ?? [])
                .map { subagent in
                    makeSubagentSnapshot(
                        from: subagent,
                        observation: readObservation(at: subagent.rolloutPath),
                        titleOverrides: titleOverrides,
                        currentDate: currentDate,
                        completedRetention: effectiveCompletedRetention
                    )
                }
                .sorted(by: subagentPrecedes)

            return ThreadSnapshot(
                id: record.id,
                title: titleOverrides[record.id] ?? record.title,
                status: record.isArchived
                    ? .idle
                    : (approval == nil
                        ? (incident.map(displayStatus) ?? (displayedActivity == nil ? state.status : .running))
                        : .needsAction),
                statusChangedAt: record.isArchived
                    ? record.updatedAt
                    : (approval?.requestedAt ?? incident?.occurredAt ?? displayedActivity?.startedAt ?? state.changedAt),
                updatedAt: record.updatedAt,
                latestEventAt: observation.latestEventAt,
                latestTaskStartedAt: record.isArchived ? nil : observation.latestTaskStartedAt,
                completionEventAt: record.isArchived || approval != nil || incident != nil || displayedActivity != nil
                    ? nil
                    : observation.completionEventAt,
                tokenUsage: tokenUsage,
                compaction: CompactionSnapshot(history: history, activity: displayedActivity),
                subagentCount: record.subagentCount,
                activeSubagentCount: activeSubagentCount,
                subagents: subagents,
                serviceIncident: record.isArchived ? nil : incident,
                isArchived: record.isArchived,
                model: record.model ?? observation.model,
                reasoningEffort: record.reasoningEffort ?? observation.reasoningEffort
            )
        }
        .sorted(by: snapshotPrecedes)

        let rolloutHealth: DataSourceHealthStatus
        if rolloutSuccessCount + rolloutFailureCount == 0 {
            rolloutHealth = .notUsed
        } else if rolloutFailureCount > 0 {
            rolloutHealth = .degraded("\(rolloutFailureCount) 个任务的 Rollout 不可用，状态可能回退")
        } else {
            rolloutHealth = .healthy
        }

        return ThreadStatusLoadResult(
            snapshots: snapshots,
            health: DataSourceHealthReport(
                taskDatabase: .healthy,
                renameIndex: renameHealth,
                rollout: rolloutHealth,
                serviceLogs: serviceLogsHealth,
                rolloutSuccessCount: rolloutSuccessCount,
                rolloutFailureCount: rolloutFailureCount,
                lastSuccessfulRefreshAt: nil
            )
        )
    }

    private func activeIncident(
        _ incident: ServiceIncident?,
        observation: RolloutObservation
    ) -> ServiceIncident? {
        guard let incident else {
            return nil
        }
        if let latestTaskStartedAt = observation.latestTaskStartedAt,
           latestTaskStartedAt > incident.occurredAt {
            return nil
        }
        if incident.phase == .retrying,
           observation.status == .justCompleted,
           let completedAt = observation.statusChangedAt,
           completedAt > incident.occurredAt {
            return nil
        }
        return incident
    }

    private func activeApproval(
        _ approval: DesktopApproval?,
        observation: RolloutObservation,
        incident: ServiceIncident?,
        compactionActivity: CompactionActivity?
    ) -> DesktopApproval? {
        guard let approval else {
            return nil
        }
        let clearingDates = [
            observation.latestTaskStartedAt,
            observation.completionEventAt,
            observation.interruptionEventAt,
            incident?.occurredAt,
            compactionActivity?.startedAt
        ].compactMap { $0 }
        guard !clearingDates.contains(where: { $0 > approval.requestedAt }) else {
            return nil
        }
        return approval
    }

    private func displayStatus(for incident: ServiceIncident) -> ThreadDisplayStatus {
        switch incident.phase {
        case .retrying: .warning
        case .failed: .error
        }
    }

    private func makeSubagentSnapshot(
        from record: SubagentRecord,
        observation: RolloutObservation,
        titleOverrides: [String: String],
        currentDate: Date,
        completedRetention: TimeInterval
    ) -> SubagentSnapshot {
        let state = displayState(
            for: observation,
            fallbackDate: record.updatedAt,
            currentDate: currentDate,
            completedRetention: completedRetention
        )
        let fallbackTitle = record.title.isEmpty ? (record.agentNickname ?? "") : record.title

        return SubagentSnapshot(
            id: record.id,
            title: titleOverrides[record.id] ?? fallbackTitle,
            status: state.status,
            statusChangedAt: state.changedAt,
            updatedAt: record.updatedAt,
            latestEventAt: observation.latestEventAt,
            tokenUsage: tokenUsage(for: observation, fallbackTokens: record.tokensUsed),
            agentNickname: record.agentNickname,
            agentRole: record.agentRole,
            agentPath: record.agentPath,
            model: record.model,
            reasoningEffort: record.reasoningEffort
        )
    }

    private func taskDatabaseFailure() -> ThreadStatusLoadFailure {
        ThreadStatusLoadFailure(
            health: DataSourceHealthReport(
                taskDatabase: .unavailable("任务数据库不可用"),
                renameIndex: .notUsed,
                rollout: .notUsed,
                serviceLogs: .notUsed,
                rolloutSuccessCount: 0,
                rolloutFailureCount: 0,
                lastSuccessfulRefreshAt: nil
            )
        )
    }

    private func displayState(
        for observation: RolloutObservation,
        fallbackDate: Date,
        currentDate: Date,
        completedRetention: TimeInterval
    ) -> (status: ThreadDisplayStatus, changedAt: Date) {
        if observation.status == .justCompleted,
           let changedAt = observation.statusChangedAt,
           currentDate.timeIntervalSince(changedAt) > completedRetention {
            return (.idle, changedAt)
        }
        if observation.status == .running,
           let latestEventAt = observation.latestEventAt,
           currentDate.timeIntervalSince(latestEventAt) > runningFreshness {
            return (.unknown, latestEventAt)
        }
        return (observation.status, observation.statusChangedAt ?? fallbackDate)
    }

    private func tokenUsage(
        for observation: RolloutObservation,
        fallbackTokens: Int64
    ) -> TokenUsageSnapshot? {
        observation.tokenUsage ?? (fallbackTokens > 0
            ? TokenUsageSnapshot(
                totalTokens: fallbackTokens,
                cumulative: nil,
                currentTurn: nil,
                updatedAt: nil
            )
            : nil)
    }

    private func snapshotPrecedes(_ lhs: ThreadSnapshot, _ rhs: ThreadSnapshot) -> Bool {
        if lhs.status.sortOrder != rhs.status.sortOrder {
            return lhs.status.sortOrder < rhs.status.sortOrder
        }
        let lhsEvent = lhs.latestEventAt ?? .distantPast
        let rhsEvent = rhs.latestEventAt ?? .distantPast
        if lhsEvent != rhsEvent {
            return lhsEvent > rhsEvent
        }
        return lhs.id < rhs.id
    }

    private func subagentPrecedes(_ lhs: SubagentSnapshot, _ rhs: SubagentSnapshot) -> Bool {
        if lhs.status.sortOrder != rhs.status.sortOrder {
            return lhs.status.sortOrder < rhs.status.sortOrder
        }
        let lhsEvent = lhs.latestEventAt ?? .distantPast
        let rhsEvent = rhs.latestEventAt ?? .distantPast
        if lhsEvent != rhsEvent {
            return lhsEvent > rhsEvent
        }
        return lhs.id < rhs.id
    }
}
