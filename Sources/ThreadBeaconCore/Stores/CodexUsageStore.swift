import Combine
import Foundation

@MainActor
public final class CodexUsageStore: ObservableObject {
    @Published public private(set) var snapshot: CodexUsageSnapshot?

    private let readUsage: @Sendable () async throws -> CodexUsageSnapshot

    public init(service: CodexUsageService = CodexUsageService()) {
        readUsage = { try await service.read() }
    }

    public init(readUsage: @escaping @Sendable () async throws -> CodexUsageSnapshot) {
        self.readUsage = readUsage
    }

    public func refresh() async {
        snapshot = try? await readUsage()
    }
}
