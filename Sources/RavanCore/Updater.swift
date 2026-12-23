import Foundation

public struct Version: Comparable, CustomStringConvertible {
    private let numbers: [Int]

    public init?(_ text: String) {
        let parts = (text.hasPrefix("v") ? String(text.dropFirst()) : text).split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part in part.allSatisfy { ("0"..."9").contains($0) } ? Int(part) : nil }
        guard parts.count == 3, numbers.count == 3 else { return nil }
        self.numbers = numbers
    }

    public var description: String { numbers.map(String.init).joined(separator: ".") }
    public var tag: String { "v" + description }

    public static func < (left: Version, right: Version) -> Bool { left.numbers.lexicographicallyPrecedes(right.numbers) }

    public static var installed: Version? {
        let info = NSDictionary(contentsOfFile: AppLauncher.appPath + "/Contents/Info.plist")
        return (info?["CFBundleShortVersionString"] as? String).flatMap(Version.init)
    }
}

public struct Release: Equatable {
    public let version: Version
    public let notes: String

    public init(version: Version, notes: String) {
        self.version = version
        self.notes = notes
    }

    public init(_ data: Data) throws {
        guard let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let version = (reply["tag_name"] as? String).flatMap(Version.init) else { throw WireError(description: "GitHub did not return a release.") }
        self.init(version: version, notes: reply["body"] as? String ?? "")
    }

    public static func latest(_ done: @escaping (Result<Release, Error>) -> Void) {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/krarjun90/ravan/releases/latest")!)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { data, _, error in
            done(Result { if let error { throw error } else { return try Release(data ?? Data()) } })
        }.resume()
    }
}

public struct Updater {
    let script: String
    let folder: URL

    public init(script: String = AppLauncher.appPath + "/Contents/Resources/update.sh", folder: URL = Paths.folder) {
        self.script = script
        self.folder = folder
    }

    public func install(_ version: Version) throws {
        let log = folder.appendingPathComponent("update.log")
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, log.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        posix_spawn_file_actions_adddup2(&actions, 1, 2)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))

        let command: [String] = ["/bin/bash", script, version.tag, folder.appendingPathComponent("source").path]
        var arguments: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) } + [nil]
        defer { arguments.forEach { free($0) } }
        var process: pid_t = 0
        let started = posix_spawn(&process, "/bin/bash", &actions, &attributes, &arguments, environ)
        guard started == 0 else { throw WireError(description: String(cString: strerror(started))) }

        var status: Int32 = 0
        while waitpid(process, &status, 0) < 0, errno == EINTR {}
        guard status == 0 else {
            let output = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
            throw WireError(description: output.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").suffix(8).joined(separator: "\n"))
        }
    }
}
