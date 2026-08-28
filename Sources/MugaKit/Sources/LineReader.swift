import Foundation

/// Chunked NDJSON line reader.
///
/// Deliberately not `FileHandle.bytes.lines`: that is an `AsyncSequence` with a task hop per
/// element, measurably slow across a corpus this size (2.4 GB, 1,742 files on the machine this
/// was built against). Reading 256 KB at a time and splitting on newlines keeps a full rescan
/// in the seconds range rather than minutes.
///
/// Also supports resuming from a byte offset, which is what makes live tailing cheap: the
/// watcher records where it stopped and only ever parses bytes appended since.
public final class LineReader {
    private let handle: FileHandle
    private var buffer = Data()
    private let chunkSize: Int
    private var atEOF = false

    public private(set) var offset: UInt64

    public init(url: URL, startingAt offset: UInt64 = 0, chunkSize: Int = 256 * 1024) throws {
        self.handle = try FileHandle(forReadingFrom: url)
        self.chunkSize = chunkSize
        self.offset = offset
        if offset > 0 { try handle.seek(toOffset: offset) }
    }

    deinit { try? handle.close() }

    /// Next complete line, or nil at end of file.
    ///
    /// A trailing partial line (the file is mid-append) is NOT returned — it stays buffered and
    /// `offset` is not advanced past it, so the next pass sees it whole. Parsing half a JSON
    /// object is the classic tailing bug and this is where it gets prevented.
    public func next() throws -> Data? {
        while true {
            if let idx = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<idx]
                let consumed = buffer.distance(from: buffer.startIndex, to: idx) + 1
                buffer = buffer[buffer.index(after: idx)...]
                offset += UInt64(consumed)
                if line.isEmpty { continue }
                return Data(line)
            }
            if atEOF { return nil }
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty {
                atEOF = true
                // Any remaining bytes are an incomplete line; leave them for the next pass.
                return nil
            }
            buffer.append(chunk)
        }
    }

    /// Byte length of the file right now, for deciding whether a tail pass is even needed.
    public static func size(of url: URL) -> UInt64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return UInt64(values?.fileSize ?? 0)
    }
}
