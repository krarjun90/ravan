import Foundation

public enum Paths {
    public static var folder: URL {
        if let custom = ProcessInfo.processInfo.environment["RAVAN_HOME"] { return URL(fileURLWithPath: custom) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Ravan")
    }

    public static var socket: String { folder.appendingPathComponent("ravan.sock").path }
    public static var database: String { folder.appendingPathComponent("ravan.sqlite").path }

    public static var lock: String { folder.appendingPathComponent("ravan.lock").path }

    public static func prepare() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    }
}
