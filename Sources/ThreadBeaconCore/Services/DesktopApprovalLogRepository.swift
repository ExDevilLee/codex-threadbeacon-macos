import Foundation

public final class DesktopApprovalLogRepository: @unchecked Sendable {
    private let logRootURL: URL
    private let parser: DesktopApprovalLogParser
    private let maximumFiles: Int
    private let lock = NSLock()
    private var activeProcessID: String?
    private var fileStates: [URL: FileReadState] = [:]
    private var events: [DesktopApprovalLogEvent] = []

    public init(
        logRootURL: URL = CodexPaths.desktopLogsDirectoryURL,
        parser: DesktopApprovalLogParser = DesktopApprovalLogParser(),
        maximumFiles: Int = 8
    ) {
        self.logRootURL = logRootURL
        self.parser = parser
        self.maximumFiles = max(1, maximumFiles)
    }

    public func loadPendingApprovals(
        threadIDs: Set<String>
    ) throws -> [String: DesktopApproval] {
        guard !threadIDs.isEmpty else {
            return [:]
        }
        let selection = try currentProcessSelection()

        lock.lock()
        defer { lock.unlock() }

        guard let selection else {
            resetState()
            return [:]
        }
        if activeProcessID != selection.processID {
            resetState()
            activeProcessID = selection.processID
        }
        if try selection.files.contains(where: fileWasTruncated) {
            resetState()
            activeProcessID = selection.processID
        }
        for url in selection.files {
            try readAppendedLines(from: url, processID: selection.processID)
        }

        return parser.pendingApprovals(from: events).filter { threadIDs.contains($0.key) }
    }

    private func currentProcessSelection() throws -> ProcessLogSelection? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: logRootURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return nil
        }
        guard let enumerator = FileManager.default.enumerator(
            at: logRootURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var candidates: [ProcessLogFile] = []
        for case let url as URL in enumerator {
            guard let processID = processID(for: url.lastPathComponent) else {
                continue
            }
            let values = try url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard values.isRegularFile == true else {
                continue
            }
            candidates.append(ProcessLogFile(
                url: url,
                processID: processID,
                modifiedAt: values.contentModificationDate ?? .distantPast
            ))
        }
        guard let currentProcessID = candidates.max(by: logFilePrecedes)?.processID else {
            return nil
        }
        let files = candidates
            .filter { $0.processID == currentProcessID }
            .sorted(by: logFilePrecedes)
            .suffix(maximumFiles)
            .map(\.url)
        return ProcessLogSelection(processID: currentProcessID, files: Array(files))
    }

    private func processID(for fileName: String) -> String? {
        guard fileName.hasPrefix("codex-desktop-"),
              let marker = fileName.range(of: "-t0-") else {
            return nil
        }
        return String(fileName[..<marker.lowerBound])
    }

    private func logFilePrecedes(_ lhs: ProcessLogFile, _ rhs: ProcessLogFile) -> Bool {
        if lhs.modifiedAt != rhs.modifiedAt {
            return lhs.modifiedAt < rhs.modifiedAt
        }
        return lhs.url.path < rhs.url.path
    }

    private func fileWasTruncated(_ url: URL) throws -> Bool {
        guard let state = fileStates[url] else {
            return false
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        return size < state.offset
    }

    private func readAppendedLines(from url: URL, processID: String) throws {
        var state = fileStates[url] ?? FileReadState()
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: state.offset)
        let appended = try handle.readToEnd() ?? Data()
        state.offset += UInt64(appended.count)

        var buffered = state.trailingData
        buffered.append(appended)
        let parts = buffered.split(separator: 0x0A, omittingEmptySubsequences: false)
        let hasCompleteLastLine = buffered.last == 0x0A
        let completeParts = parts.dropLast()
        state.trailingData = hasCompleteLastLine ? Data() : Data(parts.last ?? Data.SubSequence())

        for part in completeParts {
            let line = String(decoding: part, as: UTF8.self)
            if let event = parser.event(from: line, processID: processID) {
                events.append(event)
            }
        }
        fileStates[url] = state
    }

    private func resetState() {
        activeProcessID = nil
        fileStates = [:]
        events = []
    }
}

private struct ProcessLogSelection {
    let processID: String
    let files: [URL]
}

private struct ProcessLogFile {
    let url: URL
    let processID: String
    let modifiedAt: Date
}

private struct FileReadState {
    var offset: UInt64 = 0
    var trailingData = Data()
}
