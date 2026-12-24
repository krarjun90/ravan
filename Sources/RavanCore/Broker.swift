import Foundation

public struct BrokerError: Error, CustomStringConvertible, Equatable {
    public let description: String
}

public final class Broker {
    public static let historyAge: TimeInterval = 7 * 24 * 3600
    public static let goneAfter: TimeInterval = 15
    public static let maxChoices = 9

    public var onChange: (Question) -> Void = { _ in }

    private let store: Store
    private let now: () -> Date
    private let condition = NSCondition()
    private var openSessions: [String: Int] = [:]
    private var lastSeen: [String: Date] = [:]
    private var waiters: [Int: Int] = [:]
    private let startedAt: Date

    public init(store: Store, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.now = now
        startedAt = now()
    }

    public func ask(_ text: String, choices: [String] = [], agent: String, project: String = "", session: String? = nil,
                    deadlineSeconds: Double? = nil, defaultAnswer: String? = nil, owner: String? = nil, ownerProcess: Int32? = nil) throws -> Question {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw BrokerError(description: "The question is empty.") }
        guard choices.count <= Self.maxChoices else { throw BrokerError(description: "Give \(Self.maxChoices) choices at most.") }
        guard (deadlineSeconds == nil) == (defaultAnswer == nil) else {
            throw BrokerError(description: "A deadline and a default answer go together.")
        }
        let saved = try locked {
            try store.insert(Question(id: 0, text: text, choices: choices, agent: agent, project: project, session: session,
                                      createdAt: now(), deadline: deadlineSeconds.map { now().addingTimeInterval($0) }, defaultAnswer: defaultAnswer,
                                      owner: owner, ownerProcess: ownerProcess))
        }
        onChange(saved)
        return saved
    }

    public func wait(_ id: Int, seconds: Double, session: String? = nil) throws -> Question {
        let limit = Date().addingTimeInterval(seconds)
        return try locked {
            guard var question = try store.find(id) else { throw BrokerError(description: "There is no question \(id).") }
            if question.status == .waiting, let session, question.session != session {
                question.session = session
                try store.update(question)
            }
            waiters[id, default: 0] += 1
            defer { waiters[id] = waiters[id, default: 1] == 1 ? nil : waiters[id, default: 1] - 1 }
            while question.status == .waiting, condition.wait(until: limit) {
                question = try store.find(id) ?? question
            }
            return question
        }
    }

    @discardableResult
    public func answer(_ id: Int, _ text: String) throws -> Question {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw BrokerError(description: "The answer is empty.") }
        return try close(id) {
            $0.status = .answered
            $0.answer = text
        }
    }

    @discardableResult
    public func withdraw(_ id: Int, reason: String?) throws -> Question {
        try close(id) {
            $0.status = .withdrawn
            $0.reason = reason
        }
    }

    public func unread(owner: String?, process: Int32?) throws -> [Question] {
        try locked {
            try store.unread().filter { question in
                let isSameSession = owner != nil && question.owner == owner
                let isSameProcess = process != nil && question.ownerProcess == process && question.session.map { openSessions[$0] != nil } ?? false
                return (isSameSession || isSameProcess) && (question.status != .waiting || waiters[question.id] == nil)
            }
        }
    }

    public func markRead(_ id: Int) throws {
        try locked {
            guard var question = try store.find(id), question.status != .waiting else { return }
            question.isRead = true
            try store.update(question)
        }
    }

    public func sessionOpened(_ session: String) {
        locked { openSessions[session, default: 0] += 1 }
    }

    public func sessionClosed(_ session: String) {
        locked {
            openSessions[session, default: 1] -= 1
            if openSessions[session] == 0 {
                openSessions[session] = nil
                lastSeen[session] = now()
            }
        }
    }

    public func tick() throws {
        for question in try waiting() {
            if let deadline = question.deadline, deadline <= now() {
                try close(question.id) {
                    $0.status = .expired
                    $0.answer = $0.defaultAnswer
                }
            } else if isGone(question) {
                try close(question.id) { $0.status = .gone }
            }
        }
        try locked { try store.deleteClosed(before: now().addingTimeInterval(-Self.historyAge)) }
    }

    public func waiting() throws -> [Question] { try locked { try store.waiting() } }

    public func history(page: Int) throws -> Page<Question> { try locked { try store.history(page: page) } }

    private func isGone(_ question: Question) -> Bool {
        guard let session = question.session else { return false }
        return locked {
            openSessions[session] == nil && now().timeIntervalSince(lastSeen[session] ?? max(startedAt, question.createdAt)) >= Self.goneAfter
        }
    }

    @discardableResult
    private func close(_ id: Int, _ change: (inout Question) -> Void) throws -> Question {
        let (question, changed) = try locked { () -> (Question, Bool) in
            guard var question = try store.find(id) else { throw BrokerError(description: "There is no question \(id).") }
            guard question.status == .waiting else { return (question, false) }
            change(&question)
            question.closedAt = now()
            try store.update(question)
            condition.broadcast()
            return (question, true)
        }
        if changed { onChange(question) }
        return question
    }

    private func locked<Result>(_ work: () throws -> Result) rethrows -> Result {
        condition.lock()
        defer { condition.unlock() }
        return try work()
    }
}
