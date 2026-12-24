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

    func testCursorGetsTheToolsInANewFile() throws {
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".cursor"), withIntermediateDirectories: true)
        let step = try step("Give Cursor the Ravan tools")
        XCTAssertFalse(step.isDone())
        try step.apply()
        XCTAssertTrue(step.isDone())
        XCTAssertEqual(try text(".cursor/mcp.json"), """
        {
          "mcpServers": {
            "ravan": { "command": "/Applications/Ravan.app/Contents/Helpers/ravan", "args": ["mcp"] }
          }
        }

        """)
    }

    func testOtherCursorServersAndSettingsStayAsTheyAre() throws {
        let added = #""ravan": { "command": "/r", "args": ["mcp"] }"#
        XCTAssertEqual(try Installer.addingServer("/r", to: "{\n  \"mcpServers\": {\n    \"notes\": { \"url\": \"http://localhost:1\" }\n  }\n}\n"),
                       "{\n  \"mcpServers\": {\n    \(added),\n    \"notes\": { \"url\": \"http://localhost:1\" }\n  }\n}\n")
        XCTAssertEqual(try Installer.addingServer("/r", to: "{\n  \"mcpServers\": {}\n}\n"), "{\n  \"mcpServers\": {\n    \(added)\n  }\n}\n")
        XCTAssertEqual(try Installer.addingServer("/r", to: "{\n  \"theme\": \"dark\"\n}\n"),
                       "{\n  \"mcpServers\": {\n    \(added)\n  },\n  \"theme\": \"dark\"\n}\n")
    }

    func testACursorFileThatIsNotPlainJSONIsNotChanged() throws {
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".cursor"), withIntermediateDirectories: true)
        let broken = "{ // my servers\n}"
        try broken.write(to: home.appendingPathComponent(".cursor/mcp.json"), atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try step("Give Cursor the Ravan tools").apply()) {
            XCTAssertEqual("\($0)", "The file is not plain JSON, so Ravan did not change it.")
        }
        XCTAssertEqual(try text(".cursor/mcp.json"), broken)
    }

    func testGeminiIsConnectedOnlyWhenItsCommandIsInstalled() {
        let titles = { (gemini: String?) in Installer(home: self.home, app: "/Applications/Ravan.app", claude: nil, gemini: gemini).steps.map(\.title) }
        XCTAssertTrue(titles("/usr/local/bin/gemini").contains("Give Gemini CLI the Ravan tools"))
        XCTAssertFalse(titles(nil).contains("Give Gemini CLI the Ravan tools"))
    }

    private let hook = #"{ "hooks": [{ "type": "command", "command": "/r", "args": ["hook", "stop"], "asyncRewake": true, "timeout": 86400 }] }"#

    func testTheStopHookIsAddedNextToOtherHooksAndSettings() throws {
        XCTAssertEqual(try Installer.addingHook(Installer.chatHook, "/r", to: ""), "{\n  \"hooks\": {\n    \"Stop\": [\n      \(hook)\n    ]\n  }\n}\n")
        XCTAssertEqual(try Installer.addingHook(Installer.chatHook, "/r", to: "{\n  \"model\": \"opus\"\n}\n"),
                       "{\n  \"hooks\": {\n    \"Stop\": [\n      \(hook)\n    ]\n  },\n  \"model\": \"opus\"\n}\n")
        XCTAssertEqual(try Installer.addingHook(Installer.chatHook, "/r", to: "{\n  \"hooks\": {\n    \"SessionEnd\": []\n  }\n}\n"),
                       "{\n  \"hooks\": {\n    \"Stop\": [\n      \(hook)\n    ],\n    \"SessionEnd\": []\n  }\n}\n")
        let other = #"{ "hooks": [{ "type": "command", "command": "say done" }] }"#
        XCTAssertEqual(try Installer.addingHook(Installer.chatHook, "/r", to: "{\n  \"hooks\": {\n    \"Stop\": [\n      \(other)\n    ]\n  }\n}\n"),
                       "{\n  \"hooks\": {\n    \"Stop\": [\n      \(hook),\n      \(other)\n    ]\n  }\n}\n")
    }

    func testSettingsThatWouldChangeInAnotherPlaceAreLeftAlone() {
        XCTAssertThrowsError(try Installer.addingHook(Installer.chatHook, "/r", to: #"{ "x": { "hooks": { "Stop": [] } }, "hooks": { "Stop": [] } }"#))
        XCTAssertThrowsError(try Installer.addingHook(Installer.chatHook, "/r", to: "{ // mine\n}"))
    }

    func testTheStopHookStepIsDoneAfterItIsApplied() throws {
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        let steps = Installer(home: home, app: "/Applications/Ravan.app", claude: "/usr/bin/false").steps
        let step = try XCTUnwrap(steps.first { $0.title == "Catch questions that Claude leaves in the chat" })
        XCTAssertFalse(step.isDone())
        try step.apply()
        XCTAssertTrue(step.isDone())
    }

    func testAgentsThatAreNotInstalledAreSkipped() throws {
        try FileManager.default.removeItem(at: home.appendingPathComponent(".codex"))
        XCTAssertEqual(Installer(home: home, app: "/Applications/Ravan.app", claude: nil).steps.map(\.title),
                       ["Start Ravan at login and restart it after a crash", "Add the ravan command"])
    }

    func testClaudeReadsEveryAnswerThroughTwoHooksAndTheOtherHooksStay() throws {
        let settings = home.appendingPathComponent(".claude/settings.json")
        try FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "{\n  \"hooks\": {\n    \"Stop\": [\n      { \"hooks\": [{ \"type\": \"command\", \"command\": \"beep\" }] }\n    ]\n  }\n}\n".write(to: settings, atomically: true, encoding: .utf8)
        let step = try XCTUnwrap(Installer(home: home, app: "/Applications/Ravan.app", claude: "/usr/bin/false").steps.first { $0.title == "Make sure that Claude reads every answer" })
        XCTAssertFalse(step.isDone())
        try step.apply()
        XCTAssertTrue(step.isDone())
        let entry = #"{ "hooks": [{ "type": "command", "command": "/Applications/Ravan.app/Contents/Helpers/ravan", "args": ["hook", "unread"], "timeout": 10 }] }"#
        XCTAssertEqual(try text(".claude/settings.json"), """
        {
          "hooks": {
            "SessionStart": [
              \(entry)
            ],
            "Stop": [
              \(entry),
              { "hooks": [{ "type": "command", "command": "beep" }] }
            ]
          }
        }

        """)
    }

    func testTheTwoStopHooksAreInstalledSeparately() throws {
        let chat = try Installer.addingHook(Installer.chatHook, "/r", to: "{}")
        XCTAssertTrue(Installer.hasHook(Installer.chatHook, "/r", chat))
        XCTAssertFalse(Installer.hasHook(Installer.unreadHooks[0], "/r", chat))
    }
}
