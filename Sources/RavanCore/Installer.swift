import Foundation

public struct InstallStep {
    public let title: String
    public let detail: String
    public let isDone: () -> Bool
    public let apply: () throws -> Void
}

public struct Installer {
    static let ruleStart = "<!-- ravan:start -->"
    static let ruleEnd = "<!-- ravan:end -->"
    static let rule = """
    \(ruleStart)
    ## Ask through Ravan

    When you need a decision, an approval or a missing fact from me and cannot continue without it, use the
    `ravan` MCP tools: `ask`, then `wait`. Without MCP, run `ravan ask "question" --choice "first" --wait`.

    - Put the choice you suggest first.
    - Withdraw the question with `withdraw` as soon as you no longer need the answer.
    - Never put secrets, card numbers or customer data in a question.
    \(ruleEnd)
    """

    let home: URL
    let app: String
    let claude: String?

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, app: String = AppLauncher.appPath, claude: String?) {
        self.home = home
        self.app = app
        self.claude = claude
    }

    var helper: String { app + "/Contents/Helpers/ravan" }
    var codexFolder: URL { home.appendingPathComponent(".codex") }
    var launchAgent: URL { home.appendingPathComponent("Library/LaunchAgents/\(AppLauncher.label).plist") }

    public var steps: [InstallStep] {
        var steps = [startAtLogin, commandLink]
        if let claude { steps += [claudeTools(claude), ruleStep(home.appendingPathComponent(".claude/CLAUDE.md"))] }
        if FileManager.default.fileExists(atPath: codexFolder.path) { steps += [codexTools, ruleStep(codexFolder.appendingPathComponent("AGENTS.md"))] }
        return steps
    }

    static func addingRule(to text: String) -> String {
        if let start = text.range(of: ruleStart), let end = text.range(of: ruleEnd, range: start.upperBound..<text.endIndex) {
            return text.replacingCharacters(in: start.lowerBound..<end.upperBound, with: rule)
        }
        let body = text.trimmingCharacters(in: .newlines)
        return (body.isEmpty ? "" : body + "\n\n") + rule + "\n"
    }

    var codexSection: String {
        """
        [mcp_servers.ravan]
        command = "\(helper)"
        args = ["mcp"]
        tool_timeout_sec = 1800
        """
    }

    var launchAgentContent: Data {
        let content: [String: Any] = [
            "Label": AppLauncher.label,
            "ProgramArguments": [app + "/Contents/MacOS/Ravan"],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Interactive"
        ]
        return (try? PropertyListSerialization.data(fromPropertyList: content, format: .xml, options: 0)) ?? Data()
    }

    private var startAtLogin: InstallStep {
        InstallStep(title: "Start Ravan at login and restart it after a crash", detail: "Creates \(launchAgent.path)",
                    isDone: { (try? Data(contentsOf: launchAgent)) == launchAgentContent },
                    apply: {
                        try FileManager.default.createDirectory(at: launchAgent.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try launchAgentContent.write(to: launchAgent)
                        let domain = "gui/\(getuid())"
                        AppLauncher.run("/bin/launchctl", ["bootout", "\(domain)/\(AppLauncher.label)"])
                        AppLauncher.run("/usr/bin/pkill", ["-x", "Ravan"])
                        let result = AppLauncher.run("/bin/launchctl", ["bootstrap", domain, launchAgent.path])
                        guard result.status == 0 else { throw WireError(description: result.output) }
                    })
    }

    private var commandLink: InstallStep {
        let link = home.appendingPathComponent(".local/bin/ravan")
        return InstallStep(title: "Add the ravan command", detail: "Links \(link.path) to \(helper)",
                           isDone: { (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == helper },
                           apply: {
                               try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
                               if (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) != nil { try FileManager.default.removeItem(at: link) }
                               try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: helper)
                           })
    }

    private func claudeTools(_ claude: String) -> InstallStep {
        let arguments = ["mcp", "add", "--scope", "user", "ravan", "--", helper, "mcp"]
        return InstallStep(title: "Give Claude Code the Ravan tools", detail: "Runs: claude \(arguments.joined(separator: " "))",
                           isDone: { AppLauncher.run(claude, ["mcp", "get", "ravan"]).status == 0 },
                           apply: {
                               let result = AppLauncher.run(claude, arguments)
                               guard result.status == 0 else { throw WireError(description: result.output) }
                           })
    }

    private var codexTools: InstallStep {
        let config = codexFolder.appendingPathComponent("config.toml")
        return InstallStep(title: "Give Codex the Ravan tools", detail: "Adds to \(config.path):\n\(codexSection)",
                           isDone: { read(config).contains("[mcp_servers.ravan]") },
                           apply: {
                               let body = read(config).trimmingCharacters(in: .newlines)
                               try write((body.isEmpty ? "" : body + "\n\n") + codexSection + "\n", to: config)
                           })
    }

    private func ruleStep(_ file: URL) -> InstallStep {
        InstallStep(title: "Tell agents when to use Ravan", detail: "Adds to \(file.path):\n\(Self.rule)",
                    isDone: { read(file).contains(Self.rule) },
                    apply: { try write(Self.addingRule(to: read(file)), to: file) })
    }

    private func read(_ file: URL) -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }

    private func write(_ text: String, to file: URL) throws {
        let target = file.resolvingSymlinksInPath()
        if FileManager.default.fileExists(atPath: target.path) {
            guard (try? String(contentsOf: target, encoding: .utf8)) != nil else { throw WireError(description: "Cannot read \(target.path).") }
            let backup = target.appendingPathExtension("before-ravan")
            if !FileManager.default.fileExists(atPath: backup.path) { try FileManager.default.copyItem(at: target, to: backup) }
        }
        try text.write(to: target, atomically: true, encoding: .utf8)
    }
}
