import ThreadBeaconCore
import Foundation

@main
enum ThreadBeaconProbe {
    static func main() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.contains("--rate-limits-schema") {
            try await dumpRateLimitsSchema()
            return
        }
        try await dumpThreads()
    }

    private static func dumpThreads() async throws {
        let repository = SQLiteThreadRepository(databaseURL: CodexPaths.stateDatabaseURL)
        let loader = ThreadStatusLoader(repository: repository)
        let snapshots = try await loader.load(limit: 8)
        let grouped = Dictionary(grouping: snapshots, by: \.status)

        print("threads=\(snapshots.count)")
        for status in ThreadDisplayStatus.allCases {
            print("status.\(status.rawValue)=\(grouped[status]?.count ?? 0)")
        }
    }

    /// Step-0 诊断：通过 Codex app-server 调 `account/rateLimits/read`，打印完整 rateLimits JSON，
    /// 用于确认 PLUS / 中转站账号下是否带 plan/tier 标签（决定 `CodexAccountResolver` 的 Tier-1 映射）。
    /// 在 PLUS 账号和中转站账号下各跑一次：`swift run ThreadBeaconProbe --rate-limits-schema`
    private static func dumpRateLimitsSchema() async throws {
        let executable = try CodexCLIResolver().resolve()
        let process = Process()
        process.executableURL = executable
        process.arguments = ["app-server", "--stdio"]
        process.environment = CodexCLIResolver.launchEnvironment(for: executable)
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = Pipe()

        let collector = ProbeCollector(input: input.fileHandleForWriting)
        output.fileHandleForReading.readabilityHandler = { handle in
            collector.receive(handle.availableData)
        }
        try process.run()
        collector.sendInitialize()
        let finished = collector.wait(timeout: .now() + 10)
        output.fileHandleForReading.readabilityHandler = nil
        input.fileHandleForWriting.closeFile()
        if process.isRunning { process.terminate() }
        process.waitUntilExit()

        guard finished, let result = collector.result else {
            print("rate-limits: <no response within timeout>")
            return
        }

        if let data = try? JSONSerialization.data(
            withJSONObject: result,
            options: [.prettyPrinted, .sortedKeys]
        ),
           let text = String(data: data, encoding: .utf8) {
            print("rateLimits raw result:")
            print(text)
        } else {
            print("rateLimits: \(result)")
        }
        if let primary = (result["rateLimits"] as? [String: Any])?["primary"] as? [String: Any] {
            print("primary keys: \(primary.keys.sorted())")
        }
    }
}

private final class ProbeCollector: @unchecked Sendable {
    private let input: FileHandle
    private let lock = NSLock()
    private let completion = DispatchSemaphore(value: 0)
    private var buffered = Data()
    private var hasRequested = false
    fileprivate(set) var result: [String: Any]?

    init(input: FileHandle) {
        self.input = input
    }

    func sendInitialize() {
        send([
            "id": 1,
            "method": "initialize",
            "params": [
                "clientInfo": ["name": "ThreadBeaconProbe", "version": "1"],
                "capabilities": [:]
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
        if id == 1, !hasRequested {
            hasRequested = true
            send(["id": 2, "method": "account/rateLimits/read", "params": NSNull()])
            return
        }
        guard id == 2, let response = message["result"] as? [String: Any] else { return }
        result = response
        completion.signal()
    }

    private func send(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        input.write(data)
        input.write(Data([0x0A]))
    }
}
