import XCTest
@testable import RavanCore

final class UnreadAnswerTests: SocketTestCase {
    private var sent: [[String: Any]] = []
    private let lock = NSLock()

    private func agent(_ owner: String? = "chat-1", process: Int32 = 100) -> AgentSession {
        AgentSession(path: socketPath, holdsQuestions: true, owner: owner, ownerProcess: process, waitSlice: 0.2)
    }

    private func check(_ event: String, session: String = "chat-1", process: Int32 = 100, isContinuing: Bool = false) throws -> String? {
        let input = #"{"hook_event_name":"\#(event)","session_id":"\#(session)","stop_hook_active":\#(isContinuing)}"#
        let hook = UnreadHook(event: try UnreadEvent(Data(input.utf8)), session: AgentSession(path: socketPath, holdsQuestions: false), process: process, recheckAfter: 0.05)
        guard let report = try hook.run() else { return nil }
        hook.markReported()
        let output = try XCTUnwrap(try JSONSerialization.jsonObject(with: report) as? [String: Any])
        if event == "Stop" {
            XCTAssertEqual(output["decision"] as? String, "block")
            return output["reason"] as? String
        }
        let specific = output["hookSpecificOutput"] as? [String: Any]
        XCTAssertEqual(specific?["hookEventName"] as? String, "SessionStart")
        return specific?["additionalContext"] as? String
    }

    func testClaudeCannotStopWhileNobodyWaitsForAnOpenQuestion() throws {
        let question = try ask(agent(), "Merge now?")
        XCTAssertEqual(try check("Stop"), """
        Ravan has questions from this session that you have not finished:
        - 1 "Merge now?": no answer yet. Call the ravan wait tool with id \(question.id). If you no longer need the answer, call withdraw.
        """)
    }

    func testAnAnswerNobodyReadIsGivenToClaudeOnce() throws {
        let question = try ask(agent(), "Merge now?")
        try broker.answer(question.id, "Wait for CI")
        XCTAssertEqual(try check("Stop"), """
        Ravan has questions from this session that you have not finished:
        - 1 "Merge now?": the user answered "Wait for CI".
        """)
        XCTAssertNil(try check("Stop"))
    }

    func testClaudeCanStopWhileAWaitRunsInTheBackground() throws {
        let session = agent()
        let question = try ask(session, "Merge now?")
        let done = expectation(description: "answered")
        DispatchQueue.global().async { _ = try? session.wait(question.id); done.fulfill() }
        try eventually("the wait did not start") { try broker.unread(owner: "chat-1", process: 100).isEmpty }
        XCTAssertNil(try check("Stop"))
        try broker.answer(question.id, "yes")
        wait(for: [done], timeout: 5)
    }

    func testClaudeIsRemindedOfAnOpenQuestionOnlyOncePerTurnSoThatItCannotLoop() throws {
        _ = try ask(agent(), "Merge now?")
        XCTAssertNotNil(try check("Stop"))
        XCTAssertNil(try check("Stop", isContinuing: true))
        XCTAssertNotNil(try check("Stop"))
    }

    func testAnAnswerThatArrivesDuringTheReminderTurnIsStillGiven() throws {
        let question = try ask(agent(), "Merge now?")
        try broker.answer(question.id, "yes")
        XCTAssertNotNil(try check("Stop", isContinuing: true))
    }

    func testAWithdrawnQuestionIsNotReported() throws {
        let session = agent()
        _ = try session.withdraw(try ask(session, "Merge now?").id, reason: nil)
        XCTAssertNil(try check("Stop"))
    }

    func testOtherSessionsAreNotToldAboutTheQuestion() throws {
        _ = try ask(agent(), "Merge now?")
        XCTAssertNil(try check("Stop", session: "chat-2", process: 200))
    }

    func testTheQuestionIsFoundAfterClearGivesTheSameWindowANewSessionId() throws {
        _ = try ask(agent(), "Merge now?")
        XCTAssertNotNil(try check("Stop", session: "chat-after-clear", process: 100))
    }

    func testAnAgentWithoutASessionIdIsFoundByItsProcess() throws {
        _ = try ask(agent(nil, process: 300), "Merge now?")
        XCTAssertNotNil(try check("Stop", session: "chat-9", process: 300))
        XCTAssertNil(try check("Stop", session: "chat-9", process: 301))
    }

    func testAResumedSessionHearsAboutQuestionsThatClosedWhenItExited() throws {
        var question = try ask(agent(), "Merge now?")
        question.status = .gone
        try Store(path: folder.appendingPathComponent("db").path).update(question)
        XCTAssertEqual(try check("SessionStart", process: 999), """
        Ravan has questions from this session that you have not finished:
        - 1 "Merge now?": closed without an answer, because the session was not connected. Ask again if you still need it.
        """)
        XCTAssertNil(try check("SessionStart", process: 999))
    }

    func testAnExpiredQuestionReportsTheDefaultAnswer() throws {
        let question = try agent().ask("Cart age?", choices: [], agent: "Claude", project: "", deadlineSeconds: 0.01, defaultAnswer: "7 days")
        Thread.sleep(forTimeInterval: 0.05)
        try broker.tick()
        XCTAssertEqual(try check("Stop"), """
        Ravan has questions from this session that you have not finished:
        - \(question.id) "Cart age?": no answer in time. Use your default answer "7 days".
        """)
    }

    func testNothingIsReportedWhenTheAppIsClosed() throws {
        _ = try ask(agent(), "Merge now?")
        server.stop()
        XCTAssertNil(try check("Stop"))
    }

    private lazy var mcp = MCPServer(session: agent(), project: "blog") { data in
        let message = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        self.lock.withLock { self.sent.append(message) }
    }

    private func send(_ message: [String: Any]) throws { mcp.receive(try JSONSerialization.data(withJSONObject: message)) }

    private func call(_ id: Int, _ tool: String, _ arguments: [String: Any]) throws {
        try send(["jsonrpc": "2.0", "id": id, "method": "tools/call", "params": ["name": tool, "arguments": arguments]])
    }

    private func hasReply(_ id: Int) -> Bool { lock.withLock { sent.contains { $0["id"] as? Int == id } } }

    func testAnAnswerThatWaitReturnedIsNotReportedAgain() throws {
        try call(1, "ask", ["question": "Merge now?"])
        eventually("ask did not return") { hasReply(1) }
        try broker.answer(1, "yes")
        try call(2, "wait", ["id": 1])
        try eventually("the answer was not marked as read") { try broker.unread(owner: "chat-1", process: 100).isEmpty }
        XCTAssertTrue(hasReply(2))
    }

    func testAnAnswerToACancelledWaitIsStillReported() throws {
        try call(1, "ask", ["question": "Merge now?"])
        eventually("ask did not return") { hasReply(1) }
        try call(2, "wait", ["id": 1])
        try eventually("the wait did not start") { try broker.unread(owner: "chat-1", process: 100).isEmpty }
        try send(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 2]])
        try broker.answer(1, "yes")
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertFalse(hasReply(2))
        XCTAssertEqual(try check("Stop"), """
        Ravan has questions from this session that you have not finished:
        - 1 "Merge now?": the user answered "yes".
        """)
    }

    func testAnAppRestartKeepsTheQuestionsOfAnAgentThatIsStillOpen() throws {
        let session = agent()
        let question = try ask(session, "Merge now?")
        server.stop()
        var clock = Date()
        broker = Broker(store: try Store(path: folder.appendingPathComponent("db").path), now: { clock })
        server = SocketServer(broker: broker, path: socketPath)
        try server.start()
        Thread.sleep(forTimeInterval: 1.5)
        clock.addTimeInterval(60)
        try broker.tick()
        XCTAssertEqual(try broker.waiting().map(\.id), [question.id])
        withExtendedLifetime(session) {}
    }

    func testControlASecondCopyOfTheAppClosesQuestionsItDoesNotKnow() throws {
        let session = agent()
        _ = try ask(session, "Merge now?")
        var clock = Date()
        let second = Broker(store: try Store(path: folder.appendingPathComponent("db").path), now: { clock })
        clock.addTimeInterval(60)
        try second.tick()
        XCTAssertEqual(try broker.history(page: 0).items.map(\.status), [.gone])
        withExtendedLifetime(session) {}
    }
}
