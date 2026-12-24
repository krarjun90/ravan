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
    let gemini: String?

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, app: String = AppLauncher.appPath, claude: String?, gemini: String? = nil) {
        self.home = home
        self.app = app
        self.claude = claude
        self.gemini = gemini
    }

    var helper: String { app + "/Contents/Helpers/ravan" }
    var codexFolder: URL { home.appendingPathComponent(".codex") }
    var cursorFolder: URL { home.appendingPathComponent(".cursor") }
    var launchAgent: URL { home.appendingPathComponent("Library/LaunchAgents/\(AppLauncher.label).plist") }

    public var steps: [InstallStep] {
        var steps = [startAtLogin, commandLink]
        if let claude { steps += [claudeTools(claude), ruleStep(home.appendingPathComponent(".claude/CLAUDE.md")), unreadHook, stopHook] }
        if FileManager.default.fileExists(atPath: codexFolder.path) { steps += [codexTools, ruleStep(codexFolder.appendingPathComponent("AGENTS.md"))] }
        if FileManager.default.fileExists(atPath: cursorFolder.path) { steps.append(cursorTools) }
        if let gemini { steps += [geminiTools(gemini), ruleStep(home.appendingPathComponent(".gemini/GEMINI.md"))] }
        return steps
    }

    static func addingServer(_ helper: String, to text: String) throws -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}" : text
        guard let config = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw WireError(description: "The file is not plain JSON, so Ravan did not change it.")
        }
        let servers = config["mcpServers"] as? [String: Any]
        let entry = "\"ravan\": { \"command\": \"\(helper)\", \"args\": [\"mcp\"] }"
        let result: String
        if let servers, let brace = text.range(of: #""mcpServers"\s*:\s*\{"#, options: .regularExpression) {
            result = text.replacingCharacters(in: brace, with: text[brace] + "\n    " + entry + (servers.isEmpty ? "\n  " : ","))
        } else if let brace = text.range(of: "{") {
            result = text.replacingCharacters(in: brace, with: "{\n  \"mcpServers\": {\n    " + entry + "\n  }" + (config.isEmpty ? "\n" : ","))
        } else {
            result = text
        }
        guard hasServer(result) else { throw WireError(description: "Ravan did not find where to add its entry, so it did not change the file.") }
        return result.hasSuffix("\n") ? result : result + "\n"
    }

    static func hasServer(_ text: String) -> Bool {
        let config = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        return (config?["mcpServers"] as? [String: Any])?["ravan"] != nil
    }

    static let chatHook = (event: "Stop", arguments: ["hook", "stop"], options: "\"asyncRewake\": true, \"timeout\": 86400")
    static let unreadHooks = ["Stop", "SessionStart"].map { (event: $0, arguments: ["hook", "unread"], options: "\"timeout\": 10") }

    static func addingHook(_ hook: (event: String, arguments: [String], options: String), _ helper: String, to text: String) throws -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}" : text
        guard var settings = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else {
            throw WireError(description: "The file is not plain JSON, so Ravan did not change it.")
        }
        let arguments = hook.arguments.map { "\"\($0)\"" }.joined(separator: ", ")
        let entry = "{ \"hooks\": [{ \"type\": \"command\", \"command\": \"\(helper)\", \"args\": [\(arguments)], \(hook.options) }] }"
        let hooks = settings["hooks"] as? [String: Any], groups = hooks?[hook.event] as? [Any]
        let place: (pattern: String, added: String, next: String)
        if let groups {
            place = ("\"\(hook.event)\"\\s*:\\s*\\[", "\n      " + entry, groups.isEmpty ? "\n    " : ",")
        } else if let hooks {
            place = (#""hooks"\s*:\s*\{"#, "\n    \"\(hook.event)\": [\n      " + entry + "\n    ]", hooks.isEmpty ? "\n  " : ",")
        } else {
            place = (#"\{"#, "\n  \"hooks\": {\n    \"\(hook.event)\": [\n      " + entry + "\n    ]\n  }", settings.isEmpty ? "\n" : ",")
        }
        guard let range = text.range(of: place.pattern, options: .regularExpression) else {
            throw WireError(description: "Ravan did not find where to add its hook, so it did not change the file.")
        }
        let result = text.replacingCharacters(in: range, with: text[range] + place.added + place.next)
        var wanted = hooks ?? [:]
        wanted[hook.event] = [try JSONSerialization.jsonObject(with: Data(entry.utf8))] + (groups ?? [])
        settings["hooks"] = wanted
        guard let changed = (try? JSONSerialization.jsonObject(with: Data(result.utf8))) as? NSDictionary, changed.isEqual(to: settings) else {
            throw WireError(description: "Ravan did not find where to add its hook, so it did not change the file.")
        }
        return result.hasSuffix("\n") ? result : result + "\n"
    }

    static func hasHook(_ hook: (event: String, arguments: [String], options: String), _ helper: String, _ text: String) -> Bool {
        let settings = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
        let groups = (settings?["hooks"] as? [String: Any])?[hook.event] as? [[String: Any]] ?? []
        return groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.contains {
            $0["command"] as? String == helper && ($0["args"] as? [String])?.starts(with: hook.arguments) == true
        }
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

    private var unreadHook: InstallStep {
        let settings = home.appendingPathComponent(".claude/settings.json")
        return InstallStep(title: "Make sure that Claude reads every answer",
                           detail: """
                           Adds a Stop hook and a SessionStart hook to \(settings.path): \(helper) hook unread
                           If Claude asked through Ravan and does not wait for the answer, the hook tells Claude before it stops, and again when you resume the session.
                           """,
                           isDone: { Self.unreadHooks.allSatisfy { Self.hasHook($0, helper, read(settings)) } },
                           apply: {
                               let text = try Self.unreadHooks.filter { !Self.hasHook($0, helper, read(settings)) }
                                   .reduce(read(settings)) { try Self.addingHook($1, helper, to: $0) }
                               try write(text, to: settings)
                           })
    }

    private var stopHook: InstallStep {
        let settings = home.appendingPathComponent(".claude/settings.json")
        return InstallStep(title: "Catch questions that Claude leaves in the chat",
                           detail: """
                           Adds a Stop hook to \(settings.path): \(helper) hook stop
                           If you do not reply for 60 seconds, a small Claude model reads the last reply. If Claude needs an answer, Ravan asks you.
                           """,
                           isDone: { Self.hasHook(Self.chatHook, helper, read(settings)) },
                           apply: { try write(try Self.addingHook(Self.chatHook, helper, to: read(settings)), to: settings) })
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

    private var cursorTools: InstallStep {
        let config = cursorFolder.appendingPathComponent("mcp.json")
        return InstallStep(title: "Give Cursor the Ravan tools", detail: "Adds ravan to mcpServers in \(config.path): \(helper) mcp",
                           isDone: { Self.hasServer(read(config)) },
                           apply: { try write(try Self.addingServer(helper, to: read(config)), to: config) })
    }

    private func geminiTools(_ gemini: String) -> InstallStep {
        let arguments = ["mcp", "add", "--scope", "user", "--timeout", "1800000", "ravan", helper, "mcp"]
        return InstallStep(title: "Give Gemini CLI the Ravan tools", detail: "Runs: gemini \(arguments.joined(separator: " "))",
                           isDone: { Self.hasServer(read(home.appendingPathComponent(".gemini/settings.json"))) },
                           apply: {
                               let result = AppLauncher.run(gemini, arguments)
                               guard result.status == 0 else { throw WireError(description: result.output) }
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
