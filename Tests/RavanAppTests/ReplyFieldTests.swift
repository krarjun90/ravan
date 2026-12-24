import RavanCore
import SwiftUI
import XCTest
@testable import RavanApp

final class ReplyFieldTests: XCTestCase {
    private var window: NSWindow!
    private var model: DrawerModel!
    private var broker: Broker!
    private let suite = "ravan-reply-tests"

    override func setUpWithError() throws {
        _ = NSApplication.shared
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        broker = Broker(store: try Store(path: ":memory:"))
        model = DrawerModel(broker: broker, defaults: defaults)
    }

    override func tearDown() {
        window?.close()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func showDrawer(asking text: String, choices: [String] = []) throws -> NSTextView {
        _ = try broker.ask(text, choices: choices, agent: "Claude")
        model.open(at: nil)
        window = NSWindow(contentRect: .init(x: 0, y: 0, width: 400, height: 500), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: DrawerView(model: model))
        settle()
        return try XCTUnwrap(views(of: NSTextView.self).first)
    }

    private func settle() {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }

    private func views<Kind: NSView>(of kind: Kind.Type) -> [Kind] {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return all(window.contentView!).compactMap { $0 as? Kind }
    }

    func testTheDrawerHasNoStandardTextFieldBecauseMacOSOpensItsPasswordPanelUnderOne() throws {
        _ = try showDrawer(asking: "Which name?", choices: ["Ravan", "Hukum"])
        XCTAssertEqual(views(of: NSTextField.self).filter(\.isEditable).count, 0)
    }

    func testPastedTextBecomesTheDraftWithoutItsFormatting() throws {
        let field = try showDrawer(asking: "Which name?")
        let clipboard = NSPasteboard(name: .init("ravan-reply-tests"))
        defer { clipboard.releaseGlobally() }
        clipboard.clearContents()
        clipboard.writeObjects([NSAttributedString(string: "Slow Trains", attributes: [.font: NSFont.boldSystemFont(ofSize: 40)])])
        XCTAssertTrue(field.readSelection(from: clipboard))
        XCTAssertEqual(model.draft, "Slow Trains")
        XCTAssertEqual(field.font?.pointSize, 14)
    }

    func testReturnSendsTheAnswer() throws {
        let field = try showDrawer(asking: "Which name?")
        field.insertText("Slow Trains", replacementRange: field.selectedRange())
        field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(model.waiting.count, 0)
        XCTAssertEqual(try broker.history(page: 0).items.first?.answer, "Slow Trains")
    }

    func testOptionReturnStartsANewLineInsteadOfSending() throws {
        let field = try showDrawer(asking: "Which name?")
        field.insertText("One", replacementRange: field.selectedRange())
        field.doCommand(by: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        XCTAssertEqual(model.draft, "One\n")
        XCTAssertEqual(model.waiting.count, 1)
    }

    func testTheFieldHasTheKeyboardOnlyWhenTheQuestionHasNoChoices() throws {
        let open = try showDrawer(asking: "Which name?")
        XCTAssertTrue(window.firstResponder === open)
        window.close()
        let withChoices = try showDrawer(asking: "Which one?", choices: ["A", "B"])
        XCTAssertFalse(window.firstResponder === withChoices)
    }

    func testTheFieldGrowsWithTheTextAndStopsAtFiveLines() {
        let one = ReplyField.height(of: "", width: 300)
        XCTAssertEqual(ReplyField.height(of: "Hello", width: 300), one)
        XCTAssertEqual(ReplyField.height(of: "One\n", width: 300), one * 2)
        XCTAssertEqual(ReplyField.height(of: "1\n2\n3\n4\n5\n6\n7", width: 300), one * 5)
    }

    func testTheEditMenuGivesTheUsualShortcutsToTheTextField() throws {
        let menu = try XCTUnwrap(EditMenu.make().item(withTitle: "Edit")?.submenu)
        let shortcuts = menu.items.filter { !$0.isSeparatorItem }.map { "\($0.title) \($0.keyEquivalent) \($0.action.map(NSStringFromSelector) ?? "")" }
        XCTAssertEqual(shortcuts, ["Undo z undo:", "Redo Z redo:", "Cut x cut:", "Copy c copy:", "Paste v paste:", "Select All a selectAll:"])
    }
}
