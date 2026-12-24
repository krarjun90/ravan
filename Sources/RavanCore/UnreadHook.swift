import Foundation

public struct UnreadEvent: Decodable {
    let name: String
    let session: String
    let isContinuing: Bool?

    enum CodingKeys: String, CodingKey {
        case name = "hook_event_name", session = "session_id", isContinuing = "stop_hook_active"
    }

    public init(_ data: Data) throws { self = try JSONDecoder().decode(UnreadEvent.self, from: data) }

    var isStop: Bool { name == "Stop" }
}

public final class UnreadHook {
    private let event: UnreadEvent
    private let session: AgentSession
    private let process: Int32
    private let recheckAfter: Double
    private var reported: [Question] = []

    public init(event: UnreadEvent, session: AgentSession, process: Int32, recheckAfter: Double = 0.5) {
        self.event = event
        self.session = session
        self.process = process
        self.recheckAfter = recheckAfter
    }

    public func run() throws -> Data? {
        reported = unread()
        if reported.contains(where: { $0.status == .waiting }) {
            Thread.sleep(forTimeInterval: recheckAfter)
            reported = unread()
        }
        guard !reported.isEmpty else { return nil }
        let text = "Ravan has questions from this session that you have not finished:\n" + reported.map(Self.line).joined(separator: "\n")
        let output: [String: Any] = event.isStop
            ? ["decision": "block", "reason": text]
            : ["hookSpecificOutput": ["hookEventName": event.name, "additionalContext": text]]
        return try JSONSerialization.data(withJSONObject: output)
    }

    public func markReported() {
        for question in reported where question.status != .waiting { session.markRead(question.id) }
    }

    private func unread() -> [Question] {
        let questions = (try? session.unread(owner: event.session, process: process)) ?? []
        return event.isStop && event.isContinuing == true ? questions.filter { $0.status != .waiting } : questions
    }

    private static func line(_ question: Question) -> String {
        let start = "- \(question.id) \"\(question.text)\": "
        switch question.status {
        case .answered: return start + "the user answered \"\(question.answer ?? "")\"."
        case .expired: return start + "no answer in time. Use your default answer \"\(question.answer ?? "")\"."
        case .waiting: return start + "no answer yet. Call the ravan wait tool with id \(question.id). If you no longer need the answer, call withdraw."
        case .gone, .withdrawn: return start + "closed without an answer, because the session was not connected. Ask again if you still need it."
        }
    }
}
