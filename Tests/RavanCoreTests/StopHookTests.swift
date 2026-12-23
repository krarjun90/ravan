import XCTest
@testable import RavanCore

final class StopHookTests: SocketTestCase {
    private var transcript: String { folder.appendingPathComponent("chat.jsonl").path }
    private let postgres = FoundQuestion(text: "Store sessions in Postgres or Redis?", choices: ["Postgres", "Redis"])

    override func setUpWithError() throws {
        try super.setUpWithError()
        try #"{"type":"user","timestamp":"2020-01-01T00:00:00.000Z"}"#.appending("\n").write(toFile: transcript, atomically: true, encoding: .utf8)
    }

    private func event(_ message: String = "Postgres or Redis?", tasks: String = "[]") throws -> StopEvent {
        try StopEvent(Data(#"{"transcript_path":"\#(transcript)","cwd":"/code/blog","last_assistant_message":"\#(message)","background_tasks":\#(tasks)}"#.utf8))
    }

    private func hook(_ event: StopEvent, delay: Double = 0, isSessionOpen: @escaping () -> Bool = { true }, find: @escaping (String) throws -> FoundQuestion?) -> StopHook {
        StopHook(event: event, session: AgentSession(path: socketPath, holdsQuestions: true), delay: delay, poll: 0.05, isSessionOpen: isSessionOpen, find: find)
    }

    private func addLine(_ type: String, sidechain: Bool = false) throws {
        let file = try XCTUnwrap(FileHandle(forWritingAtPath: transcript))
        file.seekToEndOfFile()
        file.write(Data(#"{"type":"\#(type)","isSidechain":\#(sidechain),"timestamp":"2099-01-01T00:00:00.000Z"}"#.appending("\n").utf8))
    }

    private func whenAsked(_ action: @escaping (Question) -> Void) {
        DispatchQueue.global().async {
            self.eventually("nothing was asked") {
                guard let question = try? self.broker.waiting().first else { return false }
                action(question)
                return true
            }
        }
    }

    func testAQuestionLeftInTheChatIsAskedAndTheAnswerGoesBackToClaude() throws {
        var source = "", choices: [String] = []
        whenAsked { source = $0.source; choices = $0.choices; _ = try? self.broker.answer($0.id, "Redis") }
        let reply = try hook(event()) { $0 == "Postgres or Redis?" ? self.postgres : nil }.run()
        XCTAssertEqual(reply, """
        The user did not reply in the terminal, so Ravan asked them: "Store sessions in Postgres or Redis?"
        The user answered: "Redis"
        Continue with this answer.
        """)
        XCTAssertEqual(source, "Claude, blog")
        XCTAssertEqual(choices, ["Postgres", "Redis"])
    }

    func testAFinishedReportIsNotAsked() throws {
        XCTAssertNil(try hook(event("All tests pass.")) { _ in nil }.run())
        XCTAssertEqual(try broker.history(page: 0).total, 0)
    }

    func testAReplyInTheTerminalBeforeTheDelayEndsMeansTheModelIsNotUsed() throws {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { try? self.addLine("user") }
        XCTAssertNil(try hook(event(), delay: 5) { _ in XCTFail("the model was used"); return nil }.run())
    }

    func testAReplyInTheTerminalAfterTheQuestionTakesTheQuestionBack() throws {
        whenAsked { _ in try? self.addLine("user") }
        XCTAssertNil(try hook(event()) { _ in self.postgres }.run())
        XCTAssertEqual(try broker.history(page: 0).items.map(\.outcome), ["Cleared by the agent: the session continued"])
    }

    func testOtherTranscriptLinesAreNotAReply() throws {
        whenAsked { question in
            try? self.addLine("assistant")
            try? self.addLine("user", sidechain: true)
            Thread.sleep(forTimeInterval: 0.3)
            _ = try? self.broker.answer(question.id, "Postgres")
        }
        XCTAssertEqual(try hook(event()) { _ in self.postgres }.run()?.contains("Postgres"), true)
    }

    func testNothingIsAskedTwiceWhileClaudeWaitsForRavan() throws {
        let waiting = try event(tasks: #"[{"id":"1","type":"MCP task","status":"running","server":"ravan","tool":"wait"}]"#)
        XCTAssertNil(try hook(waiting) { _ in XCTFail("the model was used"); return nil }.run())
    }

    func testNothingIsAskedAfterTheSessionIsClosed() throws {
        XCTAssertNil(try hook(event(), isSessionOpen: { false }) { _ in self.postgres }.run())
        XCTAssertEqual(try broker.history(page: 0).total, 0)
    }

    func testTheSessionModelIsUsedWhenHaikuIsNotAvailable() throws {
        let event = try StopEvent(Data(#"{"transcript_path":"/t","cwd":"/code/blog","model":"claude-opus-5-6"}"#.utf8))
        let arguments = QuestionFinder(claude: "/c", fallbackModel: event.model).arguments
        XCTAssertEqual(Array(arguments.prefix(5)), ["-p", "--model", "haiku", "--fallback-model", "claude-opus-5-6"])
    }

    func testAnOlderClaudeCodeThatDoesNotNameItsModelGetsNoFallback() throws {
        XCTAssertNil(try event().model)
        XCTAssertFalse(QuestionFinder(claude: "/c", fallbackModel: nil).arguments.contains("--fallback-model"))
    }

    func testTheModelOutputBecomesAQuestionOnlyWhenTheAgentNeedsAnAnswer() throws {
        let output = { (asks: Bool) in #"note {x}\#n{"type":"result","structured_output":{"asks":\#(asks),"question":"Push to main?","choices":["Yes","No"]}}"# }
        XCTAssertEqual(try QuestionFinder.read(output(true)), FoundQuestion(text: "Push to main?", choices: ["Yes", "No"]))
        XCTAssertNil(try QuestionFinder.read(output(false)))
        XCTAssertThrowsError(try QuestionFinder.read("Please log in"))
    }
}
