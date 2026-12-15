#if os(iOS)
import CaptureCore
import Foundation

// NEEDS DEVICE TEST: file protection class, backup exclusion and the free-space figure have not been checked on a
// device. Only compiled on macOS CI.

/// Free space as iOS reports it for "important" data (what the user would expect to be able to save).
struct DeviceFreeSpace: FreeSpaceSource {
    var volume: URL = URL(fileURLWithPath: NSHomeDirectory())

    struct Unknown: Error {}

    func availableBytes() throws -> Int64 {
        let values = try volume.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let bytes = values.volumeAvailableCapacityForImportantUsage else { throw Unknown() }
        return bytes
    }
}

/// The app's data folders: `Application Support/Visits` and `Application Support/Logs`.
/// Protection "complete until first user authentication" (readable after the first unlock, so background uploads
/// work while the iPad is locked) and excluded from iCloud/iTunes backup. New files inherit the folder's class.
enum AppFolders {
    static func visits() throws -> URL { try prepare("Visits") }
    static func logs() throws -> URL { try prepare("Logs") }

    private static func prepare(_ name: String) throws -> URL {
        let fm = FileManager.default
        let base = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var folder = base.appendingPathComponent(name, isDirectory: true)
        let protection: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: protection)
        try fm.setAttributes(protection, ofItemAtPath: folder.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        return folder
    }
}
#endif
