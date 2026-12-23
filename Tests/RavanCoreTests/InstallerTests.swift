import XCTest
@testable import RavanCore

final class InstallerTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
    }

    private func step(_ title: String) throws -> InstallStep {
        try XCTUnwrap(Installer(home: home, app: "/Applications/Ravan.app", claude: nil).steps.first { $0.title == title })
    }

    private func text(_ path: String) throws -> String { try String(contentsOf: home.appendingPathComponent(path), encoding: .utf8) }

    func testTheRuleIsAddedAfterExistingInstructionsAndABackupIsKept() throws {
        let file = home.appendingPathComponent(".codex/AGENTS.md")
        try "# Mine\n\nBe brief.\n".write(to: file, atomically: true, encoding: .utf8)
        let step = try step("Tell agents when to use Ravan")
        XCTAssertFalse(step.isDone())
        try step.apply()
        XCTAssertTrue(step.isDone())
        XCTAssertTrue(try text(".codex/AGENTS.md").hasPrefix("# Mine\n\nBe brief.\n\n<!-- ravan:start -->\n"))
        XCTAssertEqual(try text(".codex/AGENTS.md.before-ravan"), "# Mine\n\nBe brief.\n")
    }

    func testAnOldRuleIsReplacedAndTheTextAroundItStays() {
        let old = "before\n<!-- ravan:start -->\nold\n<!-- ravan:end -->\nafter\n"
        XCTAssertEqual(Installer.addingRule(to: old), "before\n\(Installer.rule)\nafter\n")
    }

    func testCodexGetsTheToolsAndKeepsItsOtherSettings() throws {
        try "model = \"x\"\n".write(to: home.appendingPathComponent(".codex/config.toml"), atomically: true, encoding: .utf8)
        let step = try step("Give Codex the Ravan tools")
        try step.apply()
        XCTAssertTrue(step.isDone())
        XCTAssertEqual(try text(".codex/config.toml"), """
        model = "x"

        [mcp_servers.ravan]
        command = "/Applications/Ravan.app/Contents/Helpers/ravan"
        args = ["mcp"]
        tool_timeout_sec = 1800

        """)
    }

    func testTheCommandLinkPointsIntoTheApp() throws {
        let step = try step("Add the ravan command")
        try step.apply()
        try step.apply()
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: home.appendingPathComponent(".local/bin/ravan").path),
                       "/Applications/Ravan.app/Contents/Helpers/ravan")
    }

    func testRavanRestartsAfterACrashButStaysClosedAfterQuit() throws {
        let content = Installer(home: home, app: "/Applications/Ravan.app", claude: nil).launchAgentContent
        let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: content, format: nil) as? [String: Any])
        XCTAssertEqual(plist["KeepAlive"] as? [String: Bool], ["SuccessfulExit": false])
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
        XCTAssertEqual(plist["ProgramArguments"] as? [String], ["/Applications/Ravan.app/Contents/MacOS/Ravan"])
    }

    func testAgentsThatAreNotInstalledAreSkipped() throws {
        try FileManager.default.removeItem(at: home.appendingPathComponent(".codex"))
        XCTAssertEqual(Installer(home: home, app: "/Applications/Ravan.app", claude: nil).steps.map(\.title),
                       ["Start Ravan at login and restart it after a crash", "Add the ravan command"])
    }
}
