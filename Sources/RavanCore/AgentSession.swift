import Foundation

public final class AgentSession {
    public static let maxWait: Double = 25 * 60

    public let session: String?
    private let path: String
    private let launchApp: () -> Void
    private let waitSlice: Double
    private let owner: String?
    private let ownerProcess: Int32?
    private var stopped = false

    public init(path: String = Paths.socket, holdsQuestions: Bool, owner: String? = nil, ownerProcess: Int32? = nil, waitSlice: Double = 60, launchApp: @escaping () -> Void = {}) {
        self.path = path
        self.launchApp = launchApp
        self.waitSlice = waitSlice
        self.owner = owner
        self.ownerProcess = ownerProcess
        session = holdsQuestions ? UUID().uuidString : nil
    }

    public func stop() { stopped = true }

    public func ask(_ question: String, choices: [String], agent: String, project: String, deadlineSeconds: Double?, defaultAnswer: String?) throws -> Question {
        var request = Request(.ask)
        request.question = question
        request.choices = choices
        request.agent = agent
        request.project = project
        request.session = session
        request.seconds = deadlineSeconds
        request.defaultAnswer = defaultAnswer
        request.owner = owner
        request.process = ownerProcess
        try connectApp()
        holdSession()
        return try send(request)
    }

    public func wait(_ id: Int, seconds: Double = maxWait, isCancelled: () -> Bool = { false }) throws -> Question {
        let limit = Date().addingTimeInterval(min(seconds, Self.maxWait))
        holdSession()
        while true {
            var request = Request(.wait)
            request.id = id
            request.session = session
            request.seconds = max(0, min(waitSlice, limit.timeIntervalSinceNow))
            do {
                let question = try send(request)
                if question.status != .waiting || limit.timeIntervalSinceNow <= 0 || isCancelled() { return question }
            } catch let error as ConnectionLost {
                if limit.timeIntervalSinceNow <= 0 || isCancelled() { throw error }
                launchApp()
                Thread.sleep(forTimeInterval: 1)
            }
        }
    }

    public func withdraw(_ id: Int, reason: String?) throws -> Question {
        var request = Request(.withdraw)
        request.id = id
        request.reason = reason
        try connectApp()
        return try send(request)
    }

    public func unread(owner: String, process: Int32) throws -> [Question] {
        var request = Request(.unread)
        request.owner = owner
        request.process = process
        return try exchange(request).questions ?? []
    }

    public func markRead(_ id: Int) {
        var request = Request(.read)
        request.id = id
        _ = try? exchange(request)
    }

    public func isAppRunning() -> Bool { (try? exchange(Request(.ping))) != nil }

    private func connectApp() throws {
        if isAppRunning() { return }
        launchApp()
        for _ in 0..<50 {
            Thread.sleep(forTimeInterval: 0.2)
            if isAppRunning() { return }
        }
        throw ConnectionLost()
    }

    private var holding = false

    private func holdSession() {
        guard let session, !holding else { return }
        holding = true
        let ready = DispatchSemaphore(value: 0)
        Thread.detachNewThread { [weak self, path] in
            var request = Request(.session)
            request.session = session
            while let self, !self.stopped {
                if let connection = try? Self.open(path), (try? connection.send(request)) != nil,
                   (try? connection.receive(Reply.self)) != nil {
                    ready.signal()
                    _ = try? connection.receive(Reply.self)
                }
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        _ = ready.wait(timeout: .now() + 2)
    }

    private func send(_ request: Request) throws -> Question {
        let reply = try exchange(request)
        if let error = reply.error { throw WireError(description: error) }
        guard let question = reply.question else { throw ConnectionLost() }
        return question
    }

    private func exchange(_ request: Request) throws -> Reply {
        let connection = try Self.open(path)
        do {
            try connection.send(request)
            guard let reply = try connection.receive(Reply.self) else { throw ConnectionLost() }
            return reply
        } catch is WireError {
            throw ConnectionLost()
        }
    }

    private static func open(_ path: String) throws -> Connection {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        let connection = Connection(descriptor: descriptor)
        guard try withSocketAddress(path, { Darwin.connect(descriptor, $0, $1) }) == 0 else { throw ConnectionLost() }
        return connection
    }
}

public struct ConnectionLost: Error, CustomStringConvertible, Equatable {
    public init() {}
    public var description: String { "Ravan is not running and did not start." }
}
