import Foundation

/// Reads a growing file line by line, from where the last read stopped.
///
/// Transcripts reach hundreds of megabytes, so only one chunk is held at a
/// time. `offset` moves past a line only once its newline has been read, so a
/// line Claude Code is still writing is read again when it is complete.
final class LineReader {
    static let chunkSize = 1 << 20
    /// Longer lines are skipped. The longest are pasted images, which carry no usage.
    static let longestLine = 32 << 20

    /// The start of the first line that has not been read.
    private(set) var offset: UInt64
    private(set) var skippedLines = 0
    let inode: UInt64
    let size: UInt64

    private let descriptor: Int32
    private let longestLine: Int
    private var pending: [UInt8] = []
    private var chunk = [UInt8](repeating: 0, count: LineReader.chunkSize)
    private var readPosition: UInt64
    private var isSkipping = false

    /// `resume` is used only if it still fits the file: a shorter file, or a
    /// different one under the same name, is read from the start.
    init?(path: String, resume: (offset: UInt64, inode: UInt64)? = nil, longestLine: Int = LineReader.longestLine) {
        descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { close(descriptor); return nil }
        inode = UInt64(info.st_ino)
        size = UInt64(info.st_size)
        self.longestLine = longestLine
        offset = if let resume, resume.inode == inode, resume.offset <= size { resume.offset } else { 0 }
        readPosition = offset
    }

    deinit { close(descriptor) }

    /// Reads one chunk and hands over the lines it completes. False at the end.
    func readChunk(_ line: (UnsafeRawBufferPointer) -> Void) -> Bool {
        // Decoding JSON leaves temporary objects behind; free them per chunk.
        autoreleasepool { read(line) }
    }

    private func read(_ line: (UnsafeRawBufferPointer) -> Void) -> Bool {
        var count: Int
        repeat { count = pread(descriptor, &chunk, chunk.count, off_t(readPosition)) } while count < 0 && errno == EINTR
        guard count > 0 else { return false }
        let chunkStart = readPosition
        readPosition += UInt64(count)

        chunk.withUnsafeBytes { bytes in
            var start = 0
            while start < count, let hit = memchr(bytes.baseAddress! + start, 0x0A, count - start) {
                let end = UnsafeRawPointer(hit) - bytes.baseAddress!
                if isSkipping {
                    isSkipping = false
                    skippedLines += 1
                } else if pending.isEmpty {
                    if end > start { line(UnsafeRawBufferPointer(rebasing: bytes[start..<end])) }
                } else {
                    pending.append(contentsOf: bytes[start..<end])
                    pending.withUnsafeBytes(line)
                    pending.removeAll(keepingCapacity: pending.capacity <= 4 * Self.chunkSize)
                }
                start = end + 1
                offset = chunkStart + UInt64(start)
            }
            guard start < count, !isSkipping else { return }
            if pending.count + count - start > longestLine {
                pending = []
                isSkipping = true
            } else {
                pending.append(contentsOf: bytes[start..<count])
            }
        }
        return true
    }

    /// What follows the last newline. It may be half a line; it may also be a
    /// whole one that never got its newline.
    func readTail(_ line: (UnsafeRawBufferPointer) -> Void) {
        if !pending.isEmpty { pending.withUnsafeBytes(line) }
    }
}
