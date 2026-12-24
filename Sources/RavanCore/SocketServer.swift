import Foundation

public final class SocketServer {
    private let broker: Broker
    private let path: String
    private var listener: Int32 = -1
    private let lock = NSLock()
    private var sessions: [ObjectIdentifier: Connection] = [:]

    public init(broker: Broker, path: String) {
        self.broker = broker
        self.path = path
    }

    public func start() throws {
        unlink(path)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        let bound = try withSocketAddress(path) { Darwin.bind(descriptor, $0, $1) }
        guard bound == 0, chmod(path, 0o600) == 0, listen(descriptor, 64) == 0 else {
            throw WireError(description: "Cannot listen on \(path): \(String(cString: strerror(errno)))")
        }
        listener = descriptor
        Thread.detachNewThread { [weak self] in
            while true {
                let client = accept(descriptor, nil, nil)
                if client < 0 {
                    if errno == EINTR || errno == ECONNABORTED { continue }
                    if errno == EMFILE { sleep(1); continue }
                    return
                }
                Thread.detachNewThread { self?.serve(Connection(descriptor: client)) }
            }
        }
    }

    public func stop() {
        shutdown(listener, SHUT_RDWR)
        close(listener)
        unlink(path)
        lock.withLock { sessions.values.forEach { $0.disconnect() } }
    }

    private func serve(_ connection: Connection) {
        do {
            guard let request = try connection.receive(Request.self) else { return }
            if request.operation == .session, let session = request.session {
                broker.sessionOpened(session)
                lock.withLock { sessions[ObjectIdentifier(connection)] = connection }
                defer {
                    lock.withLock { sessions[ObjectIdentifier(connection)] = nil }
                    broker.sessionClosed(session)
                }
                try connection.send(Reply())
                while try connection.receive(Request.self) != nil {}
                return
            }
            try connection.send(reply(to: request))
        } catch {
            try? connection.send(Reply(error: "\(error)"))
        }
    }

    private func reply(to request: Request) -> Reply {
        do {
            switch request.operation {
            case .ping, .session:
                return Reply()
            case .ask:
                return Reply(question: try broker.ask(request.question ?? "", choices: request.choices ?? [], agent: request.agent ?? "Agent",
                                                      project: request.project ?? "", session: request.session,
                                                      deadlineSeconds: request.seconds, defaultAnswer: request.defaultAnswer,
                                                      owner: request.owner, ownerProcess: request.process))
            case .wait:
                return Reply(question: try broker.wait(try id(request), seconds: request.seconds ?? 0, session: request.session))
            case .withdraw:
                return Reply(question: try broker.withdraw(try id(request), reason: request.reason))
            case .unread:
                return Reply(questions: try broker.unread(owner: request.owner, process: request.process))
            case .read:
                try broker.markRead(try id(request))
                return Reply()
            }
        } catch {
            return Reply(error: "\(error)")
        }
    }

    private func id(_ request: Request) throws -> Int {
        guard let id = request.id else { throw WireError(description: "The question id is missing.") }
        return id
    }
}
