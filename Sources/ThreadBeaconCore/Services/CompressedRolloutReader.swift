import Darwin
import Foundation
internal import libzstd

// Shared by the tail and history readers of one loader. Only derived metadata
// survives a read, never decompressed lines or message bodies.
final class CompressedRolloutReader: @unchecked Sendable {
    struct Summary {
        let observation: RolloutObservation
        let history: CompactionHistory
    }

    private struct Fingerprint: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let seconds: time_t
        let nanos: Int

        init(_ descriptor: Int32) throws {
            var info = stat()
            guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
                throw CocoaError(.fileReadUnknown)
            }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
        }
    }

    private let lock = NSLock()
    private var cache: [String: (Fingerprint, Result<Summary, CocoaError>)] = [:]

    func readIfNeeded(_ url: URL) throws -> Summary? {
        let path: String
        if url.path.hasSuffix(".jsonl.zst") {
            path = url.path
        } else {
            // Only a genuinely absent plain file permits fallback, never a read error.
            var info = stat()
            guard url.pathExtension == "jsonl", lstat(url.path, &info) != 0, errno == ENOENT else {
                return nil
            }
            path = url.path + ".zst"
        }

        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        return try lock.withLock {
            let key = try Fingerprint(fd)
            if let (previous, result) = cache[path], previous == key { return try result.get() }
            let result: Result<Summary, CocoaError>
            do {
                result = .success(try decode(file))
            } catch let error as CocoaError where error.code == .fileReadCorruptFile {
                result = .failure(error)
            }
            guard try Fingerprint(fd) == key else { throw CocoaError(.fileReadUnknown) }
            if cache.count >= 128, let victim = cache.keys.first { cache.removeValue(forKey: victim) }
            cache[path] = (key, result)
            return try result.get()
        }
    }

    private func decode(_ file: FileHandle) throws -> Summary {
        guard let stream = ZSTD_createDStream() else { throw CocoaError(.fileReadUnknown) }
        defer { ZSTD_freeDStream(stream) }
        var remaining = ZSTD_initDStream(stream)
        guard ZSTD_isError(remaining) == 0 else { throw CocoaError(.fileReadUnknown) }
        var output = Data(count: ZSTD_DStreamOutSize())
        var scanner = CompactionHistoryRepository.ArchiveScanner()
        let limit = RolloutTailParser.maximumBytes
        var tail = Data()
        var truncated = false
        while let block = try file.read(upToCount: ZSTD_DStreamInSize()), !block.isEmpty {
            try block.withUnsafeBytes { bytes in
                var input = ZSTD_inBuffer(src: bytes.baseAddress, size: bytes.count, pos: 0)
                var flush = false
                repeat {
                    let count = output.withUnsafeMutableBytes { buffer in
                        var out = ZSTD_outBuffer(dst: buffer.baseAddress, size: buffer.count, pos: 0)
                        remaining = ZSTD_decompressStream(stream, &out, &input)
                        return out.pos
                    }
                    guard ZSTD_isError(remaining) == 0 else { throw CocoaError(.fileReadCorruptFile) }
                    flush = remaining > 0 && count == output.count
                    let chunk = output.prefix(count)
                    scanner.append(chunk)
                    tail.append(chunk)
                    if tail.count > limit * 2 {
                        tail = Data(tail.suffix(limit))
                        truncated = true
                    }
                } while input.pos < input.size || flush
            }
        }
        // A complete first frame followed by a partial one is still a failed read.
        guard remaining == 0 else { throw CocoaError(.fileReadCorruptFile) }
        let observation = RolloutTailParser().parseTail(
            Data(tail.suffix(limit)), truncated: truncated || tail.count > limit
        )
        return Summary(observation: observation, history: scanner.history)
    }
}
