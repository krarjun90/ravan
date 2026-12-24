import Foundation
import RavanCore

let usage = """
usage:
  ravan ask "question" [--choice "answer"]... [--wait] [--agent name] [--minutes n --default "answer"]
  ravan wait <id>
  ravan withdraw <id> [--reason "text"]
  ravan mcp        MCP server over stdio
  ravan install    connect your AI tools, start at login
  ravan hook unread    for Claude Code: tell Claude about answers it has not read
  ravan hook stop [--after seconds]    for Claude Code: send a question left in the chat to Ravan

ask prints the question id. ask --wait and wait print the answer.
exit codes: 0 answered, 1 error, 3 closed without an answer
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func find(_ command: String) -> String? {
    let folders = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init) + [NSHomeDirectory() + "/.local/bin"]
    return folders.map { $0 + "/" + command }.first(where: FileManager.default.isExecutableFile)
}

func finish(_ session: AgentSession, _ id: Int) throws -> Never {
    var question = try session.wait(id)
    while question.status == .waiting { question = try session.wait(id) }
    session.markRead(id)
    guard let answer = question.answer else {
        FileHandle.standardError.write(Data((question.outcome + "\n").utf8))
        exit(3)
    }
    print(answer)
    exit(0)
}

func install() {
    var failed = false
    for step in Installer(claude: find("claude"), gemini: find("gemini")).steps {
        if step.isDone() {
            print("Already done: \(step.title)")
            continue
        }
        print("\n\(step.title)\n\(step.detail)\nDo this? [y/N] ", terminator: "")
        fflush(stdout)
        guard readLine()?.lowercased().hasPrefix("y") == true else {
            print("Skipped.")
            continue
        }
        do {
            try step.apply()
            print("Done.")
        } catch {
            failed = true
            print("Failed: \(error)")
        }
    }
    print("\nRestart open agent sessions so that they load the tools.")
    exit(failed ? 1 : 0)
}

var arguments = Array(CommandLine.arguments.dropFirst())
let command = arguments.isEmpty ? "help" : arguments.removeFirst()
var positional: [String] = []
var options: [String: [String]] = [:]
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    if argument == "--wait" {
        options[argument] = []
    } else if argument.hasPrefix("--") {
        guard ["--choice", "--agent", "--minutes", "--default", "--reason", "--after"].contains(argument), !arguments.isEmpty else { fail("Unknown option or missing value: \(argument)\n\n\(usage)") }
        options[argument, default: []].append(arguments.removeFirst())
    } else {
        positional.append(argument)
    }
}

func questionId() -> Int {
    guard let id = positional.first.flatMap(Int.init) else { fail("Give the question id.\n\n\(usage)") }
    return id
}

let project = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).lastPathComponent

do {
    switch command {
    case "ask":
        guard positional.count == 1 else { fail(usage) }
        let minutes = options["--minutes"]?.last.map { text -> Double in
            guard let value = Double(text), value > 0 else { fail("--minutes needs a number above 0.") }
            return value
        }
        let session = AgentSession(holdsQuestions: options["--wait"] != nil, launchApp: AppLauncher.launch)
        let question = try session.ask(positional[0], choices: options["--choice"] ?? [], agent: options["--agent"]?.last ?? "Script", project: project,
                                       deadlineSeconds: minutes.map { $0 * 60 }, defaultAnswer: options["--default"]?.last)
        if options["--wait"] != nil { try finish(session, question.id) }
        print(question.id)
    case "wait":
        try finish(AgentSession(holdsQuestions: false, launchApp: AppLauncher.launch), questionId())
    case "withdraw":
        print(try AgentSession(holdsQuestions: false, launchApp: AppLauncher.launch).withdraw(questionId(), reason: options["--reason"]?.last).outcome)
    case "mcp":
        let server = MCPServer(session: AgentSession(holdsQuestions: true, owner: ProcessInfo.processInfo.environment["CLAUDE_CODE_SESSION_ID"], ownerProcess: getppid(), launchApp: AppLauncher.launch), project: project) { try? FileHandle.standardOutput.write(contentsOf: $0) }
        while let line = readLine() {
            if !line.isEmpty { server.receive(Data(line.utf8)) }
        }
    case "hook" where positional == ["unread"]:
        guard let event = try? UnreadEvent(FileHandle.standardInput.readDataToEndOfFile()) else { exit(0) }
        let hook = UnreadHook(event: event, session: AgentSession(holdsQuestions: false), process: getppid())
        guard let report = try? hook.run() else { exit(0) }
        FileHandle.standardOutput.write(report)
        hook.markReported()
    case "hook":
        guard positional == ["stop"], let claude = find("claude") else { fail(usage) }
        let event = try StopEvent(FileHandle.standardInput.readDataToEndOfFile())
        let hook = StopHook(event: event,
                            session: AgentSession(holdsQuestions: true, launchApp: AppLauncher.launch),
                            delay: options["--after"]?.last.flatMap(Double.init) ?? 60,
                            isSessionOpen: { getppid() != 1 }, find: QuestionFinder(claude: claude, fallbackModel: event.model).find)
        guard let reply = try hook.run() else { exit(0) }
        FileHandle.standardError.write(Data((reply + "\n").utf8))
        exit(2)
    case "install":
        install()
    case "help", "--help", "-h":
        print(usage)
    default:
        fail("Unknown command: \(command)\n\n\(usage)")
    }
} catch {
    fail("\(error)")
}
