import Foundation

/// A WAV says how long it is only when it is closed. If the app closes in the middle of a recording, the audio is
/// in the file but the file says that it is empty.
enum UnfinishedWAV {
    private static let headerLimit = 1 << 16

    /// Writes the missing sizes. Returns false when the file did not need it or is not a WAV.
    @discardableResult
    static func repair(_ file: URL) throws -> Bool {
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        let header = try handle.read(upToCount: headerLimit) ?? Data()
        let length = try handle.seekToEnd()
        guard length <= UInt64(UInt32.max), let sizeOffset = emptyDataSize(in: header) else { return false }
        let audio = length - UInt64(sizeOffset + 4)
        guard audio > 0 else { return false }
        try write(UInt32(audio), at: UInt64(sizeOffset), to: handle)
        try write(UInt32(length - 8), at: 4, to: handle)
        return true
    }

    /// Where the size of the audio is, if it says zero.
    private static func emptyDataSize(in header: Data) -> Int? {
        guard header.count > 12, header.prefix(4) == Data("RIFF".utf8), header[8..<12] == Data("WAVE".utf8) else { return nil }
        var offset = 12
        while offset + 8 <= header.count {
            let size = Int(header[offset + 4..<offset + 8].enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * $1.offset) })
            if header[offset..<offset + 4] == Data("data".utf8) { return size == 0 ? offset + 4 : nil }
            offset += 8 + size + size % 2
        }
        return nil
    }

    private static func write(_ value: UInt32, at offset: UInt64, to handle: FileHandle) throws {
        try handle.seek(toOffset: offset)
        try handle.write(contentsOf: withUnsafeBytes(of: value.littleEndian) { Data($0) })
    }
}
