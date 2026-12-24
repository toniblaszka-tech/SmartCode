import Foundation
import SmartCodeKit

/// iOS already encrypts every file of the app at rest (class "until first unlock"). This makes that guarantee explicit
/// for the files with personal content and pins the local databases to the same class, so a future change of the system
/// default cannot silently weaken them. "Until first unlock" – not "complete" – is deliberate: chats sync in the
/// background, which needs the files to stay readable while the iPhone is locked. API keys and tokens never live here;
/// they are in the iOS keychain (`KeychainStore`, this-device-only).
enum LocalProtection {
    /// The class that fits a background-syncing app: readable after the first unlock, encrypted before it.
    static let level = FileProtectionType.completeUntilFirstUserAuthentication

    /// A file (or directory) and, for a SwiftData/SQLite store, its `-wal` and `-shm` siblings.
    static func pin(_ url: URL) {
        set(url)
        for suffix in ["-wal", "-shm"] {
            set(URL(fileURLWithPath: url.path + suffix))
        }
    }

    /// Every file already in a directory, and the directory itself. New files there inherit the app default (the same class).
    static func pinContents(of directory: URL) {
        set(directory)
        guard let e = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else { return }
        for case let url as URL in e { set(url) }
    }

    private static func set(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.setAttributes([.protectionKey: level], ofItemAtPath: url.path)
    }
}
