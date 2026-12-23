import XCTest
@testable import RavanCore

class SocketTestCase: XCTestCase {
    var folder: URL!
    var broker: Broker!
    var server: SocketServer!
    var socketPath: String { folder.appendingPathComponent("s").path }

    override func setUpWithError() throws {
        folder = URL(fileURLWithPath: "/tmp/ravan-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try startApp()
    }

    override func tearDown() {
        server.stop()
        try? FileManager.default.removeItem(at: folder)
    }

    func startApp() throws {
        broker = Broker(store: try Store(path: folder.appendingPathComponent("db").path))
        server = SocketServer(broker: broker, path: socketPath)
        try server.start()
    }

    func eventually(_ message: String, _ check: () throws -> Bool) rethrows {
        for _ in 0..<100 {
            if try check() { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTFail(message)
    }

    func ask(_ session: AgentSession, _ text: String) throws -> Question {
        try session.ask(text, choices: ["yes", "no"], agent: "Claude", project: "blog", deadlineSeconds: nil, defaultAnswer: nil)
    }
}

final class SocketTests: SocketTestCase {
    func testAnAnswerReachesTheAgentUnchanged() throws {
        let agent = AgentSession(path: socketPath, holdsQuestions: true)
        let question = try ask(agent, "Publish \"Diwali\" 🎉\ntoday?")
        XCTAssertEqual(try broker.waiting().map(\.text), ["Publish \"Diwali\" 🎉\ntoday?"])
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { _ = try? self.broker.answer(question.id, "नहीं,\nwait") }
        XCTAssertEqual(try agent.wait(question.id).answer, "नहीं,\nwait")
    }

    func testOnlyTheOwnerCanOpenTheSocket() throws {
        let mode = try FileManager.default.attributesOfItem(atPath: socketPath)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testAWaitContinuesWhenTheAppRestarts() throws {
        let agent = AgentSession(path: socketPath, holdsQuestions: true, waitSlice: 0.2)
        let question = try ask(agent, "Still there?")
        let answered = expectation(description: "answered")
        DispatchQueue.global().async {
            XCTAssertEqual(try? agent.wait(question.id).answer, "yes")
            answered.fulfill()
        }
        server.stop()
        Thread.sleep(forTimeInterval: 0.5)
        try startApp()
        try broker.answer(question.id, "yes")
        wait(for: [answered], timeout: 5)
    }

    func testAnAgentErrorIsReportedAndNotRetried() throws {
        let agent = AgentSession(path: socketPath, holdsQuestions: false)
        XCTAssertThrowsError(try agent.wait(42)) { XCTAssertEqual("\($0)", "There is no question 42.") }
    }

    func testAskingStartsTheAppWhenItIsClosed() throws {
        server.stop()
        let agent = AgentSession(path: socketPath, holdsQuestions: false, launchApp: { try? self.startApp() })
        XCTAssertEqual(try ask(agent, "Awake?").status, .waiting)
    }
}

final class MCPServerTests: SocketTestCase {
    private var sent: [[String: Any]] = []
    private let lock = NSLock()
    private lazy var mcp = MCPServer(session: AgentSession(path: socketPath, holdsQuestions: true), project: "blog", output: record)

    private func record(_ data: Data) {
        let message = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        lock.withLock { sent.append(message) }
    }

    private func request(_ id: Int, _ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] {
        mcp.receive(try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "method": method, "params": params]))
        var found: [String: Any]?
        eventually("no response to \(method)") {
            found = lock.withLock { sent.first { $0["id"] as? Int == id } }
            return found != nil
        }
        return found ?? [:]
    }

    private func call(_ id: Int, _ tool: String, _ arguments: [String: Any]) throws -> (text: String, isError: Bool) {
        let result = try request(id, "tools/call", ["name": tool, "arguments": arguments])["result"] as? [String: Any]
        let content = result?["content"] as? [[String: Any]]
        return (content?.first?["text"] as? String ?? "", result?["isError"] as? Bool ?? true)
    }

    func testAnAgentAsksWaitsAndGetsTheAnswer() throws {
        let hello = try request(1, "initialize", ["protocolVersion": "2025-06-18", "clientInfo": ["name": "claude-code"]])["result"] as? [String: Any]
        XCTAssertEqual(hello?["protocolVersion"] as? String, "2025-06-18")
        XCTAssertLessThan(MCPServer.instructions.count, 4096, "Claude Code cuts longer instructions")

        XCTAssertEqual(try call(2, "ask", ["question": "Merge now?", "choices": ["Yes", "Wait"]]).text, #"{"id":1,"status":"waiting"}"#)
        XCTAssertEqual(try broker.waiting().map(\.source), ["Claude, blog"])
        XCTAssertEqual(try broker.waiting().map(\.choices), [["Yes", "Wait"]])

        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { _ = try? self.broker.answer(1, "Wait") }
        XCTAssertEqual(try call(3, "wait", ["id": 1]).text, #"{"answer":"Wait","id":1,"status":"answered"}"#)
    }

    func testAnAgentWithdrawsAQuestion() throws {
        _ = try call(1, "ask", ["question": "Which port?"])
        XCTAssertEqual(try call(2, "withdraw", ["id": 1, "reason": "read it in the config"]).text, #"{"id":1,"status":"withdrawn"}"#)
        XCTAssertEqual(try broker.history(page: 0).items.map(\.outcome), ["Cleared by the agent: read it in the config"])
    }

    func testADeadlineInMinutesReachesTheQuestion() throws {
        _ = try call(1, "ask", ["question": "Cart age?", "deadline_minutes": 30, "default_answer": "7 days"])
        let question = try XCTUnwrap(try broker.waiting().first)
        XCTAssertEqual(try XCTUnwrap(question.deadline).timeIntervalSince(question.createdAt), 1800, accuracy: 0.01)
        XCTAssertEqual(question.defaultAnswer, "7 days")
    }

    func testAMistakeIsExplainedToTheAgent() throws {
        let empty = try call(1, "ask", ["question": ""])
        XCTAssertTrue(empty.isError)
        XCTAssertEqual(empty.text, #"{"error":"The question is empty."}"#)
        XCTAssertEqual(try call(2, "wait", [:]).text, #"{"error":"The question id is missing."}"#)
        XCTAssertEqual((try request(3, "nope")["error"] as? [String: Any])?["code"] as? Int, -32601)
    }

    func testThreeToolsAreListed() throws {
        let tools = (try request(1, "tools/list")["result"] as? [String: Any])?["tools"] as? [[String: Any]]
        XCTAssertEqual(tools?.compactMap { $0["name"] as? String }, ["ask", "wait", "withdraw"])
    }

    func testClaudeDesktopGetsNoToolsAndNoInstructions() throws {
        mcp = MCPServer(session: AgentSession(path: socketPath, holdsQuestions: true), project: "blog", offersTools: false, output: record)
        let hello = try request(1, "initialize", ["clientInfo": ["name": "claude-code"]])["result"] as? [String: Any]
        XCTAssertNotNil(hello?["serverInfo"])
        XCTAssertNil(hello?["instructions"])
        XCTAssertEqual(((try request(2, "tools/list")["result"] as? [String: Any])?["tools"] as? [Any])?.count, 0)
    }

    func testOnlyClaudeDesktopIsSkipped() {
        XCTAssertTrue(MCPServer.isClaudeDesktop(["CLAUDE_CODE_ENTRYPOINT": "claude-desktop"]))
        XCTAssertFalse(MCPServer.isClaudeDesktop(["CLAUDE_CODE_ENTRYPOINT": "cli"]))
        XCTAssertFalse(MCPServer.isClaudeDesktop([:]))
    }

    func testKnownClientsGetReadableNames() {
        XCTAssertEqual(["claude-code", "codex-mcp-client", "zed", nil].map(MCPServer.agentName), ["Claude", "Codex", "zed", "Agent"])
    }
}
