import Foundation

public struct CodexUsageSnapshot: Equatable, Sendable {
    public let remainingPercent: Int
    public let windowDurationMinutes: Int?
    public let resetsAt: Date?
    /// rateLimits 里可能携带的账号 / 套餐标识（防御性捕获；确切字段名待 Step-0 probe 确认）。
    /// 用于 `CodexAccountResolver` 判断当前读到的是 PLUS 还是中转站账号。
    public let accountLabel: String?

    public init(usedPercent: Int, windowDurationMinutes: Int?, resetsAt: Date?, accountLabel: String? = nil) {
        remainingPercent = min(100, max(0, 100 - usedPercent))
        self.windowDurationMinutes = windowDurationMinutes
        self.resetsAt = resetsAt
        self.accountLabel = accountLabel
    }
}

public enum CodexUsageError: Error, Equatable, Sendable {
    case cliNotFound
    case unavailable
}

public struct CodexUsageService: Sendable {
    private let resolveExecutable: @Sendable () throws -> URL

    public init(resolver: CodexCLIResolver = CodexCLIResolver()) {
        resolveExecutable = { try resolver.resolve() }
    }

    public init(resolveExecutable: @escaping @Sendable () throws -> URL) {
        self.resolveExecutable = resolveExecutable
    }

    public func read() async throws -> CodexUsageSnapshot {
        let executable: URL
        do {
            executable = try resolveExecutable()
        } catch {
            throw CodexUsageError.cliNotFound
        }
        return try await Task.detached(priority: .utility) {
            try Self.read(executable: executable)
        }.value
    }

    private static func read(executable: URL) throws -> CodexUsageSnapshot {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = ["app-server", "--stdio"]
        process.environment = CodexCLIResolver.launchEnvironment(for: executable)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = Pipe()

        let collector = ResponseCollector(input: input.fileHandleForWriting)
        output.fileHandleForReading.readabilityHandler = { handle in
            collector.receive(handle.availableData)
        }

        do {
            try process.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            throw CodexUsageError.unavailable
        }
        collector.sendInitialize()

        let finished = collector.wait(timeout: .now() + 10)
        output.fileHandleForReading.readabilityHandler = nil
        input.fileHandleForWriting.closeFile()
        if process.isRunning { process.terminate() }
        process.waitUntilExit()

        guard finished, let result = collector.result else {
            throw CodexUsageError.unavailable
        }
        return result
    }
}

private final class ResponseCollector: @unchecked Sendable {
    private let input: FileHandle
    private let lock = NSLock()
    private let completion = DispatchSemaphore(value: 0)
    private var buffered = Data()
    private var hasRequestedRateLimits = false
    private(set) var result: CodexUsageSnapshot?

    init(input: FileHandle) {
        self.input = input
    }

    func sendInitialize() {
        send([
            "id": 1,
            "method": "initialize",
            "params": [
                "clientInfo": ["name": "ThreadBeacon", "version": "1"],
                "capabilities": ["experimentalApi": false]
            ]
        ])
    }

    func receive(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.withLock {
            buffered.append(data)
            while let newline = buffered.firstIndex(of: 0x0A) {
                let line = buffered.prefix(upTo: newline)
                buffered.removeSubrange(...newline)
                handle(line)
            }
        }
    }

    func wait(timeout: DispatchTime) -> Bool {
        completion.wait(timeout: timeout) == .success
    }

    private func handle(_ line: Data) {
        guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let id = message["id"] as? Int else { return }
        if id == 1, !hasRequestedRateLimits {
            hasRequestedRateLimits = true
            send(["id": 2, "method": "account/rateLimits/read", "params": NSNull()])
            return
        }
        guard id == 2,
              let response = message["result"] as? [String: Any],
              let limits = response["rateLimits"] as? [String: Any],
              let primary = limits["primary"] as? [String: Any],
              let usedPercent = primary["usedPercent"] as? Int else {
            return
        }
        let duration = primary["windowDurationMins"] as? Int
        let reset = (primary["resetsAt"] as? Int).map { Date(timeIntervalSince1970: TimeInterval($0)) }
        // 防御性捕获账号 / 套餐标签。确切字段名未知（待 Step-0 probe），先扫描常见候选键，
        // 任一非空字符串即采用；`CodexAccountResolver` 只对可识别的 plus/relay 词汇响应。
        let labelCandidateKeys = ["plan", "tier", "account", "accountType", "subscription", "product", "label"]
        var accountLabel: String?
        for key in labelCandidateKeys {
            if let value = (primary[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                accountLabel = value
                break
            }
        }
        result = CodexUsageSnapshot(
            usedPercent: usedPercent,
            windowDurationMinutes: duration,
            resetsAt: reset,
            accountLabel: accountLabel
        )
        completion.signal()
    }

    private func send(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        input.write(data)
        input.write(Data([0x0A]))
    }
}
