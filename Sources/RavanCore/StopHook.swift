import Foundation

public struct FoundQuestion: Equatable {
    public let text: String
    public let choices: [String]
}

public struct StopEvent: Decodable {
    struct Task: Decodable { let server: String? }

    public let model: String?
    let message: String?
    let transcript: String
    let folder: String
    let tasks: [Task]?

    enum CodingKeys: String, CodingKey {
        case model, message = "last_assistant_message", transcript = "transcript_path", folder = "cwd", tasks = "background_tasks"
    }

    public init(_ data: Data) throws { self = try JSONDecoder().decode(StopEvent.self, from: data) }

    var project: String { URL(fileURLWithPath: folder).lastPathComponent }
    var isWaitingForRavan: Bool { tasks?.contains { $0.server == "ravan" } ?? false }
}

public final class StopHook {
    private let event: StopEvent
    private let session: AgentSession
    private let delay: Double
    private let poll: Double
    private let isSessionOpen: () -> Bool
    private let find: (String) throws -> FoundQuestion?
    private let startedAt = ISO8601DateFormatter.string(from: Date(), timeZone: .gmt, formatOptions: [.withInternetDateTime, .withFractionalSeconds])
    private var readBytes: UInt64 = 0

    public init(event: StopEvent, session: AgentSession, delay: Double, poll: Double = 2, isSessionOpen: @escaping () -> Bool, find: @escaping (String) throws -> FoundQuestion?) {
        self.event = event
        self.session = session
        self.delay = delay
        self.poll = poll
        self.isSessionOpen = isSessionOpen
        self.find = find
    }

    public func run() throws -> String? {
        guard let message = event.message, !message.isEmpty, !event.isWaitingForRavan else { return nil }
        let end = Date().addingTimeInterval(delay)
        while end.timeIntervalSinceNow > 0 {
            if hasMovedOn() { return nil }
            Thread.sleep(forTimeInterval: poll)
        }
        guard !hasMovedOn(), let found = try find(message), !hasMovedOn() else { return nil }
        var question = try session.ask(found.text, choices: found.choices, agent: "Claude", project: event.project, deadlineSeconds: nil, defaultAnswer: nil)
        while question.status == .waiting {
            if hasMovedOn() {
                _ = try session.withdraw(question.id, reason: "the session continued")
                return nil
            }
            do { question = try session.wait(question.id, seconds: poll) } catch is ConnectionLost {}
        }
        guard question.status == .answered, let answer = question.answer else { return nil }
        return """
        The user did not reply in the terminal, so Ravan asked them: "\(question.text)"
        The user answered: "\(answer)"
        Continue with this answer.
        """
    }

    private func hasMovedOn() -> Bool { !isSessionOpen() || hasNewPrompt() }

    private func hasNewPrompt() -> Bool {
        guard let file = FileHandle(forReadingAtPath: event.transcript) else { return false }
        defer { try? file.close() }
        guard (try? file.seek(toOffset: readBytes)) != nil, let data = try? file.readToEnd(), let end = data.lastIndex(of: 10) else { return false }
        readBytes += UInt64(end - data.startIndex + 1)
        return data[..<end].split(separator: 10).contains { line in
            guard let entry = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  entry["type"] as? String == "user", entry["isSidechain"] as? Bool != true,
                  let time = entry["timestamp"] as? String else { return false }
            return time > startedAt
        }
    }
}
