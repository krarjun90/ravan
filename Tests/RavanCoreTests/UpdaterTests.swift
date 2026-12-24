import XCTest
@testable import RavanCore

final class UpdaterTests: XCTestCase {
    private func version(_ text: String) throws -> Version { try XCTUnwrap(Version(text)) }

    func testVersionsAreComparedAsNumbers() throws {
        XCTAssertLessThan(try version("1.9.0"), try version("1.10.0"))
        XCTAssertLessThan(try version("1.1.9"), try version("v1.2.0"))
        XCTAssertEqual(try version("v1.1.0"), try version("1.1.0"))
        XCTAssertEqual(try version("v1.1.0").tag, "v1.1.0")
    }

    func testOnlyThreePlainNumbersAreAVersion() {
        for text in ["", "1.1", "1.1.0.1", "1.1.0-beta", "1.1.0; rm -rf ~", "--upload-pack=x", "1.-1.0", "+1.0.0", "1..0"] {
            XCTAssertNil(Version(text), text)
        }
    }

    func testAGitHubReleaseIsRead() throws {
        let release = try Release(Data(#"{"tag_name":"v1.2.0","body":"Faster start.","html_url":"https://example.com"}"#.utf8))
        XCTAssertEqual(release, Release(version: try version("1.2.0"), notes: "Faster start."))
        XCTAssertThrowsError(try Release(Data(#"{"tag_name":"nightly","body":null}"#.utf8)))
    }

    func testAFailedUpdateReportsTheEndOfItsOutput() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("update.sh")
        try "echo \"$1 $2\"; echo 'no compiler' >&2; exit 3".write(to: script, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try Updater(script: script.path, folder: folder).install(try version("1.2.0"))) {
            XCTAssertEqual("\($0)", "v1.2.0 \(folder.path)/source\nno compiler")
        }
        try "exit 0".write(to: script, atomically: true, encoding: .utf8)
        XCTAssertNoThrow(try Updater(script: script.path, folder: folder).install(try version("1.2.0")))
    }

    func testTheUpdateRunsInItsOwnSessionSoThatItSurvivesTheAppItReplaces() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("update.sh")
        try #"[ "$(ps -o pgid= -p $$ | tr -d ' ')" = "$$" ] || { echo shared; exit 1; }"#.write(to: script, atomically: true, encoding: .utf8)
        XCTAssertNoThrow(try Updater(script: script.path, folder: folder).install(try version("1.2.0")))
    }

    func testAnUpdateStopsTheAppThatStartedIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = folder.appendingPathComponent("Rv\(UUID().uuidString.prefix(8))"), finished = folder.appendingPathComponent("finished")
        try FileManager.default.createSymbolicLink(at: app, withDestinationURL: URL(fileURLWithPath: "/bin/bash"))
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../scripts/stop.sh").standardizedFileURL.path

        let process = Process()
        process.executableURL = app
        process.arguments = ["-c", "/bin/bash -c \"'\(script)' \(app.lastPathComponent); touch '\(finished.path)'\" & sleep 5; exit 0"]
        try process.run()
        process.waitUntilExit()

        XCTAssertEqual(process.terminationReason, .uncaughtSignal)
        for _ in 0..<40 where !FileManager.default.fileExists(atPath: finished.path) { Thread.sleep(forTimeInterval: 0.05) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: finished.path), "the update did not continue after the app stopped")
    }
}
