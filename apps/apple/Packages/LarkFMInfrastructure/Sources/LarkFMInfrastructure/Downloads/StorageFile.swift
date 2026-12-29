import Foundation

/// Cache filenames are reused. Recheck the file version before deleting a confirmed item.
struct StorageFile: Hashable, Sendable {
    let url: URL
    let bytes: Int64
    private let inode: UInt64
    private let modified: Date

    static func read(_ url: URL) throws -> StorageFile? {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = attributes[.size] as? NSNumber,
                  let number = attributes[.systemFileNumber] as? NSNumber,
                  let date = attributes[.modificationDate] as? Date else {
                throw CocoaError(.fileReadUnknown)
            }
            return StorageFile(url: url, bytes: size.int64Value, inode: number.uint64Value, modified: date)
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return nil
        }
    }
}
