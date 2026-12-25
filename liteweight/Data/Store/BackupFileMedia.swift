// Photos and videos inside a backup file.

import Foundation

/// The file stays one JSON document: the archive, and after its last key `workoutMedia`, a list of files in Base64. A video
/// can be larger than the memory the app gets, so the list is written and read piece by piece. `workoutMediaStart` at the
/// very end says where it begins. Without the two keys the file is a plain archive.
enum BackupFileMedia {
    struct Item: Equatable {
        let workoutID: UUID
        let fileExtension: String
        let size: Int
        /// Where the Base64 text is in the file.
        let encoded: Range<Int>
    }

    struct Contents {
        /// What `BackupArchive.read` takes.
        let archive: Data
        var items: [Item] = []
        /// The list breaks off or makes no sense. The workouts can be restored all the same.
        var isListDamaged = false
    }

    private struct Damaged: Error {}

    private static let listStart = Data(#","workoutMedia":["#.utf8)
    private static let positionStart = Data(#"],"workoutMediaStart":"#.utf8)
    /// Full groups of three bytes, so that the pieces fit together without padding.
    private static let pieceSize = 3 * 256 * 1024

    // MARK: Writing

    static func write(_ archive: Data, media: [UUID: URL], to url: URL) throws {
        guard !media.isEmpty else {
            try archive.write(to: url, options: .atomic)
            return
        }
        guard archive.last == UInt8(ascii: "}") else { throw CocoaError(.fileWriteUnknown) }
        do {
            try archive.dropLast().write(to: url)
            let output = try FileHandle(forWritingTo: url)
            defer { try? output.close() }
            let position = try output.seekToEnd()
            try output.write(contentsOf: listStart)
            for (index, entry) in media.sorted(by: { $0.key.uuidString < $1.key.uuidString }).enumerated() {
                if index > 0 { try output.write(contentsOf: Data(",".utf8)) }
                try write(entry.value, of: entry.key, to: output)
            }
            try output.write(contentsOf: positionStart + Data("\(position)}".utf8))
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    private static func write(_ file: URL, of workoutID: UUID, to output: FileHandle) throws {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let size = Int(try input.seekToEnd())
        try input.seek(toOffset: 0)
        try output.write(contentsOf: Data(
            #"{"workout":"\#(workoutID.uuidString)","type":"\#(file.pathExtension)","size":\#(size),"data":""#.utf8
        ))
        var remaining = size
        while remaining > 0 {
            try autoreleasepool {
                guard let piece = try input.read(upToCount: min(pieceSize, remaining)), !piece.isEmpty else {
                    throw CocoaError(.fileReadUnknown)
                }
                // Only the last piece may be shorter: any other one would put padding into the middle.
                guard piece.count == remaining || piece.count % 3 == 0 else { throw CocoaError(.fileReadUnknown) }
                try output.write(contentsOf: piece.base64EncodedData())
                remaining -= piece.count
            }
        }
        try output.write(contentsOf: Data(#""}"#.utf8))
    }

    // MARK: Reading

    /// `file` may be mapped from the disk; only the archive is copied out of it.
    static func read(_ file: Data) -> Contents {
        let file = file.startIndex == 0 ? file : Data(file)
        guard let start = listPosition(in: file) else { return Contents(archive: file) }
        var contents = Contents(archive: file.prefix(start) + Data("}".utf8))
        var position = start + listStart.count
        do {
            while !file.dropFirst(position).starts(with: positionStart) {
                if !contents.items.isEmpty {
                    guard file.dropFirst(position).first == UInt8(ascii: ",") else { throw Damaged() }
                    position += 1
                }
                let item = try readItem(in: file, at: position)
                contents.items.append(item)
                position = item.encoded.upperBound + 2
            }
        } catch {
            contents.isListDamaged = true
        }
        return contents
    }

    private static func listPosition(in file: Data) -> Int? {
        let end = file.suffix(positionStart.count + 24)
        guard let key = end.range(of: positionStart, options: .backwards), file.last == UInt8(ascii: "}"),
              let digits = String(data: file[key.upperBound..<(file.endIndex - 1)], encoding: .utf8),
              let position = Int(digits), position > 0, position < key.lowerBound,
              file.dropFirst(position).starts(with: listStart) else { return nil }
        return position
    }

    private struct Head: Decodable {
        let workout: UUID
        let type: String
        let size: Int
    }

    private static func readItem(in file: Data, at position: Int) throws -> Item {
        let dataKey = Data(#","data":""#.utf8)
        guard position < file.count else { throw Damaged() }
        let window = file[position..<min(position + 512, file.count)]
        guard let key = window.range(of: dataKey),
              let head = try? JSONDecoder().decode(Head.self, from: file[position..<key.lowerBound] + Data("}".utf8)),
              head.size >= 0, head.size < file.count else { throw Damaged() }
        let start = key.upperBound
        let end = start + (head.size + 2) / 3 * 4
        guard end + 2 <= file.count, file[end..<(end + 2)] == Data(#""}"#.utf8) else { throw Damaged() }
        return Item(workoutID: head.workout, fileExtension: head.type, size: head.size, encoded: start..<end)
    }

    /// Puts the files of the `workouts` into the store, over those that are there. Returns how many didn't work.
    static func install(_ contents: Contents, of file: Data, into store: WorkoutMediaStore, workouts: Set<UUID>) -> Int {
        let file = file.startIndex == 0 ? file : Data(file)
        return contents.items.filter { workouts.contains($0.workoutID) }.reduce(0) { failures, item in
            do {
                try install(item, of: file, into: store)
                return failures
            } catch {
                return failures + 1
            }
        }
    }

    private static func install(_ item: Item, of file: Data, into store: WorkoutMediaStore) throws {
        let staged = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: false)
        defer { try? FileManager.default.removeItem(at: staged) }
        try Data().write(to: staged)
        let output = try FileHandle(forWritingTo: staged)
        defer { try? output.close() }
        var written = 0
        for start in stride(from: item.encoded.lowerBound, to: item.encoded.upperBound, by: pieceSize / 3 * 4) {
            try autoreleasepool {
                let end = min(start + pieceSize / 3 * 4, item.encoded.upperBound)
                guard let piece = Data(base64Encoded: file[start..<end]) else { throw Damaged() }
                try output.write(contentsOf: piece)
                written += piece.count
            }
        }
        guard written == item.size else { throw Damaged() }
        try output.close()
        try store.save(fileAt: staged, for: item.workoutID, fileExtension: item.fileExtension)
    }
}
