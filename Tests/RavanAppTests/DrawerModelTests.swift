import RavanCore
import XCTest
@testable import RavanApp

final class DrawerModelTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var broker: Broker!
    private var model: DrawerModel!
    private let suite = "ravan-tests"
    private lazy var defaults = UserDefaults(suiteName: suite)!

    override func setUpWithError() throws {
        broker = Broker(store: try Store(path: ":memory:"))
        defaults.removePersistentDomain(forName: suite)
        model = DrawerModel(broker: broker, defaults: defaults, now: { self.clock })
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testAutomaticStyleIsGoldInDarkModeAndWhiteInLightMode() {
        XCTAssertEqual(model.style, .automatic)
        model.systemIsDark = true
        XCTAssertEqual(model.look, .gold)
        model.systemIsDark = false
        XCTAssertEqual(model.look, .white)
    }

    func testAChosenStyleStaysTheSameInLightAndDarkMode() {
        for (style, look) in [(DrawerStyle.gold, Look.gold), (.white, .white), (.transparent, .transparent)] {
            model.style = style
            for isDark in [true, false] {
                model.systemIsDark = isDark
                XCTAssertEqual(model.look, look)
            }
        }
    }

    func testTheChosenStyleIsKeptAfterARestart() {
        model.style = .transparent
        XCTAssertEqual(DrawerModel(broker: broker, defaults: defaults).style, .transparent)
    }

    private func ask(_ texts: String...) throws {
        for text in texts { _ = try broker.ask(text, choices: ["Yes", "No"], agent: "Claude") }
        model.open(at: nil)
    }

    private var expandedText: String? { model.waiting.first { $0.id == model.expanded }?.text }

    private func answerExpanded() throws {
        model.answer(try XCTUnwrap(model.waiting.first { $0.id == model.expanded }), "Yes")
    }

    func testAnsweringTheTopQuestionExpandsTheNextOne() throws {
        try ask("Oldest?", "Middle?", "Newest?")
        XCTAssertEqual(expandedText, "Newest?")
        try answerExpanded()
        XCTAssertEqual(expandedText, "Middle?")
    }

    func testAnsweringTheLastQuestionInTheListExpandsTheOneAboveIt() throws {
        try ask("Oldest?", "Newest?")
        model.expand(model.waiting.last?.id)
        try answerExpanded()
        XCTAssertEqual(expandedText, "Newest?")
    }

    func testAnsweringTheOnlyQuestionLeavesTheDrawerEmpty() throws {
        try ask("Only?")
        try answerExpanded()
        XCTAssertEqual(model.waiting, [])
        XCTAssertNil(model.expanded)
    }

    func testAnsweringTheOnlyQuestionOnTheSecondPageGoesBackToTheFirstPage() throws {
        try ask("1?", "2?", "3?", "4?", "5?", "6?")
        model.go(to: 1)
        model.expand(model.waiting.last?.id)
        try answerExpanded()
        XCTAssertEqual(expandedText, "2?")
        XCTAssertEqual(model.page, 0)
    }

    func testADoubleClickDoesNotAnswerTheNextQuestion() throws {
        try ask("Oldest?", "Newest?")
        try answerExpanded()
        clock += 0.4
        try answerExpanded()
        XCTAssertEqual(model.waiting.map(\.text), ["Oldest?"])

        clock += 0.2
        try answerExpanded()
        XCTAssertEqual(model.waiting, [])
    }

    func testHistoryShowsClosedQuestionsAndTheIconGoesBackToWaitingOnes() throws {
        try ask("Oldest?", "Newest?")
        try answerExpanded()
        model.show(history: true)
        XCTAssertEqual(model.heading, "History")
        XCTAssertEqual(model.waitingSummary, "1 question needs you", "the About window shows this also while History is open")
        XCTAssertEqual(model.current.items.map(\.text), ["Newest?"])

        model.open(at: nil)
        XCTAssertEqual(model.heading, "1 question needs you")
        XCTAssertEqual(model.current.items.map(\.text), ["Oldest?"])
    }

    func testAWithdrawnQuestionDoesNotExpandAnotherOne() throws {
        try ask("Oldest?", "Newest?")
        try broker.withdraw(try XCTUnwrap(model.expanded), reason: nil)
        model.reload()
        XCTAssertNil(model.expanded)
    }
}
