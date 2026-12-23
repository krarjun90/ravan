import XCTest
@testable import RavanCore

final class BrokerTests: XCTestCase {
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var path = ""
    var broker: Broker!

    override func setUpWithError() throws {
        path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite").path
        broker = try reopen()
    }

    func reopen() throws -> Broker { Broker(store: try Store(path: path), now: { self.clock }) }

    func testAQuestionWaitsUntilItIsAnsweredThenMovesToHistory() throws {
        let question = try broker.ask("Keep guest carts for how long?", choices: ["30 days", "7 days"], agent: "Claude", project: "storefront")
        XCTAssertEqual(try broker.waiting().map(\.id), [question.id])
        XCTAssertEqual(question.source, "Claude, storefront")

        try broker.answer(question.id, "30 days")

        XCTAssertEqual(try broker.waiting(), [])
        XCTAssertEqual(try broker.history(page: 0).items.map(\.outcome), ["You: 30 days"])
    }

    func testEachWaitingAgentGetsOnlyTheAnswerToItsOwnQuestion() throws {
        let first = try broker.ask("First?", agent: "Claude")
        let second = try broker.ask("Second?", agent: "Codex")
        var answers: [Int: String?] = [:]
        let lock = NSLock()
        let group = DispatchGroup()
        for id in [first.id, second.id] {
            DispatchQueue.global().async(group: group) {
                let answer = try? self.broker.wait(id, seconds: 5).answer
                lock.withLock { answers[id] = answer }
            }
        }
        try broker.answer(second.id, "two")
        try broker.answer(first.id, "one")
        group.wait()
        XCTAssertEqual(answers, [first.id: "one", second.id: "two"])
    }

    func testAWaitReturnsStillWaitingWhenTheTimeRunsOut() throws {
        let question = try broker.ask("Anyone?", agent: "Claude")
        XCTAssertEqual(try broker.wait(question.id, seconds: 0.05).status, .waiting)
    }

    func testAnAnswerIsKeptForAnAgentThatAsksForItLaterEvenAfterARestart() throws {
        let question = try broker.ask("Name the file?", agent: "Claude")
        try broker.answer(question.id, "it's \"final\"\nनमस्ते 🙏")
        broker = try reopen()
        XCTAssertEqual(try broker.wait(question.id, seconds: 1).answer, "it's \"final\"\nनमस्ते 🙏")
    }

    func testWithdrawalClearsTheQuestionWithItsReason() throws {
        let question = try broker.ask("Which port?", agent: "Codex")
        try broker.withdraw(question.id, reason: "found it in the README")
        XCTAssertEqual(try broker.waiting(), [])
        XCTAssertEqual(try broker.history(page: 0).items.map(\.outcome), ["Cleared by the agent: found it in the README"])
    }

    func testAWithdrawalAfterTheAnswerTellsTheAgentTheAnswer() throws {
        let question = try broker.ask("Which port?", agent: "Codex")
        try broker.answer(question.id, "3000")
        let result = try broker.withdraw(question.id, reason: "not needed")
        XCTAssertEqual(result.status, .answered)
        XCTAssertEqual(result.answer, "3000")
    }

    func testAnAnswerAfterTheWithdrawalChangesNothing() throws {
        let question = try broker.ask("Which port?", agent: "Codex")
        try broker.withdraw(question.id, reason: nil)
        XCTAssertEqual(try broker.answer(question.id, "3000").status, .withdrawn)
        XCTAssertEqual(try broker.history(page: 0).items.map(\.outcome), ["Cleared by the agent"])
    }

    func testAQuestionIsGoneFifteenSecondsAfterItsAgentDisconnects() throws {
        broker.sessionOpened("s1")
        let question = try broker.ask("Still there?", agent: "Claude", session: "s1")
        clock += 3600
        try broker.tick()
        XCTAssertEqual(try broker.waiting().map(\.id), [question.id], "a connected agent keeps its question")

        broker.sessionClosed("s1")
        clock += 14
        try broker.tick()
        XCTAssertEqual(try broker.waiting().map(\.id), [question.id])

        clock += 1
        try broker.tick()
        XCTAssertEqual(try broker.history(page: 0).items.map(\.outcome), ["Agent is gone"])
    }

    func testAnAppRestartGivesTheAgentFifteenSecondsToReconnect() throws {
        let question = try broker.ask("Still there?", agent: "Claude", session: "s1")
        clock += 600
        broker = try reopen()
        clock += 14
        try broker.tick()
        XCTAssertEqual(try broker.waiting().map(\.id), [question.id])

        broker.sessionOpened("s1")
        clock += 600
        try broker.tick()
        XCTAssertEqual(try broker.waiting().map(\.id), [question.id])
    }

    func testAScriptQuestionWithoutASessionIsNeverGone() throws {
        let question = try broker.ask("Deploy?", agent: "script")
        clock += 30 * 24 * 3600
        try broker.tick()
        XCTAssertEqual(try broker.waiting().map(\.id), [question.id])
    }

    func testANewAgentSessionThatWaitsTakesOverTheQuestion() throws {
        let question = try broker.ask("Still there?", agent: "Claude", session: "old")
        broker.sessionOpened("new")
        _ = try broker.wait(question.id, seconds: 0.01, session: "new")
        clock += 600
        try broker.tick()
        XCTAssertEqual(try broker.waiting().map(\.id), [question.id])
    }

    func testADeadlineUsesTheDefaultAnswer() throws {
        let question = try broker.ask("Cart age?", agent: "Claude", deadlineSeconds: 1800, defaultAnswer: "7 days")
        clock += 1799
        try broker.tick()
        XCTAssertEqual(try broker.waiting().map(\.id), [question.id])

        clock += 1
        try broker.tick()
        let closed = try broker.wait(question.id, seconds: 1)
        XCTAssertEqual(closed.status, .expired)
        XCTAssertEqual(closed.answer, "7 days")
    }

    func testBadQuestionsAreRejectedWithAReason() throws {
        XCTAssertThrowsError(try broker.ask("  ", agent: "Claude")) { XCTAssertEqual("\($0)", "The question is empty.") }
        XCTAssertThrowsError(try broker.ask("Pick", choices: Array(repeating: "x", count: 10), agent: "Claude")) { XCTAssertEqual("\($0)", "Give 9 choices at most.") }
        XCTAssertThrowsError(try broker.ask("Pick", agent: "Claude", deadlineSeconds: 60)) { XCTAssertEqual("\($0)", "A deadline and a default answer go together.") }
        XCTAssertThrowsError(try broker.wait(99, seconds: 1)) { XCTAssertEqual("\($0)", "There is no question 99.") }
    }

    func testHistoryKeepsSevenDays() throws {
        let question = try broker.ask("Old?", agent: "Claude")
        try broker.answer(question.id, "yes")
        clock += 7 * 24 * 3600
        try broker.tick()
        XCTAssertEqual(try broker.history(page: 0).total, 1)

        clock += 1
        try broker.tick()
        XCTAssertEqual(try broker.history(page: 0).total, 0)
    }

    func testHistoryShowsFivePerPageNewestFirst() throws {
        for number in 1...12 {
            let question = try broker.ask("Question \(number)", agent: "Claude")
            clock += 1
            try broker.answer(question.id, "ok")
        }
        let first = try broker.history(page: 0)
        XCTAssertEqual(first.items.map(\.text), ["Question 12", "Question 11", "Question 10", "Question 9", "Question 8"])
        XCTAssertEqual(first.label, "1 to 5 of 12")
        let last = try broker.history(page: 99)
        XCTAssertEqual(last.label, "11 to 12 of 12")
        XCTAssertEqual([last.hasNewer, last.hasOlder], [true, false])
    }

    func testTheCountStopsAtNinePlus() {
        XCTAssertEqual([0, 1, 9, 10].map(countLabel), ["", "1", "9", "9+"])
    }

    func testWaitingQuestionsPageOnlyAboveFive() {
        XCTAssertFalse(Page(of: Array(1...5), index: 0).needsPager)
        let page = Page(of: Array(1...6), index: 1)
        XCTAssertEqual(page.items, [6])
        XCTAssertEqual(page.label, "6 to 6 of 6")
    }
}
