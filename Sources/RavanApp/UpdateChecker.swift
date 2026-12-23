import Foundation
import RavanCore

final class UpdateChecker {
    var onNewRelease: (Release) -> Void = { _ in }
    var isUpdating = false
    private(set) var available: Release?

    private let installed: Version
    private let defaults: UserDefaults
    private let now: () -> Date
    private let latest: (@escaping (Result<Release, Error>) -> Void) -> Void

    init(installed: Version, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
         latest: @escaping (@escaping (Result<Release, Error>) -> Void) -> Void) {
        self.installed = installed
        self.defaults = defaults
        self.now = now
        self.latest = latest
        defaults.register(defaults: ["checkForUpdates": true])
    }

    var menuTitle: String {
        guard let available else { return "Check for Updates" }
        return isUpdating ? "Updating to \(available.version)…" : "Update to \(available.version)"
    }

    func checkIfDue() {
        let last = defaults.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
        guard defaults.bool(forKey: "checkForUpdates"), !isUpdating, now().timeIntervalSince(last) >= 24 * 3600 else { return }
        check { [self] result in
            guard let release = try? result.get(), defaults.string(forKey: "announcedVersion") != release.version.description else { return }
            defaults.set(release.version.description, forKey: "announcedVersion")
            onNewRelease(release)
        }
    }

    func check(_ done: @escaping (Result<Release?, Error>) -> Void) {
        latest { [self] result in
            done(result.map { release in
                defaults.set(now(), forKey: "lastUpdateCheck")
                available = release.version > installed ? release : nil
                return available
            })
        }
    }

    func wasJustUpdated() -> Bool {
        let before = defaults.string(forKey: "lastRunVersion").flatMap(Version.init)
        defaults.set(installed.description, forKey: "lastRunVersion")
        return before.map { $0 < installed } ?? false
    }
}
