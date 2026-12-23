import RavanCore
import XCTest
@testable import RavanApp

final class UpdateCheckerTests: XCTestCase {
    private let suite = "ravan-update-tests"
    private var defaults: UserDefaults!
    private var time = Date(timeIntervalSince1970: 1_000_000)
    private var published: Result<Release, Error> = .failure(ConnectionLost())
    private var requests = 0
    private var announced: [String] = []

    override func setUp() { defaults = UserDefaults(suiteName: suite) }
    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func publish(_ version: String) throws { published = .success(Release(version: try XCTUnwrap(Version(version)), notes: "")) }

    private func checker(installed: String = "1.1.0") throws -> UpdateChecker {
        let checker = UpdateChecker(installed: try XCTUnwrap(Version(installed)), defaults: defaults, now: { self.time }) { done in
            self.requests += 1
            done(self.published)
        }
        checker.onNewRelease = { self.announced.append($0.version.description) }
        return checker
    }

    func testANewReleaseIsAnnouncedOnceAndStaysInTheMenu() throws {
        try publish("1.2.0")
        let checker = try checker()
        XCTAssertEqual(checker.menuTitle, "Check for Updates")
        checker.checkIfDue()
        time += 25 * 3600
        checker.checkIfDue()
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(announced, ["1.2.0"])
        XCTAssertEqual(checker.menuTitle, "Update to 1.2.0")
    }

    func testGitHubIsAskedOnceADay() throws {
        try publish("1.1.0")
        try checker().checkIfDue()
        time += 23 * 3600
        try checker().checkIfDue()
        XCTAssertEqual(requests, 1)
        time += 2 * 3600
        try checker().checkIfDue()
        XCTAssertEqual(requests, 2)
    }

    func testAFailedCheckIsTriedAgainAtTheNextChance() throws {
        let checker = try checker()
        checker.checkIfDue()
        checker.checkIfDue()
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(checker.menuTitle, "Check for Updates")
    }

    func testTheSameOrAnOlderReleaseIsNotAnUpdate() throws {
        for version in ["1.1.0", "1.0.9"] {
            try publish(version)
            let checker = try checker()
            checker.check { XCTAssertNil(try? $0.get()) }
            XCTAssertNil(checker.available)
        }
        XCTAssertEqual(announced, [])
    }

    func testDailyChecksCanBeTurnedOffButTheMenuStillWorks() throws {
        try publish("1.2.0")
        defaults.set(false, forKey: "checkForUpdates")
        let checker = try checker()
        checker.checkIfDue()
        XCTAssertEqual(requests, 0)
        checker.check { XCTAssertEqual(try? $0.get()?.version.description, "1.2.0") }
        XCTAssertEqual(requests, 1)
    }

    func testTheFirstStartAfterAnUpdateIsNoticedOnce() throws {
        XCTAssertFalse(try checker(installed: "1.1.0").wasJustUpdated())
        XCTAssertTrue(try checker(installed: "1.2.0").wasJustUpdated())
        XCTAssertFalse(try checker(installed: "1.2.0").wasJustUpdated())
    }
}
