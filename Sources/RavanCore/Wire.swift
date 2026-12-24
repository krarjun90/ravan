import Foundation

public struct Request: Codable, Equatable {
    public enum Operation: String, Codable {
        case ping, session, ask, wait, withdraw, unread, read
    }

    public var operation: Operation
    public var id: Int?
    public var question: String?
    public var choices: [String]?
    public var agent: String?
    public var project: String?
    public var session: String?
    public var seconds: Double?
    public var defaultAnswer: String?
    public var reason: String?
    public var owner: String?
    public var process: Int32?

    public init(_ operation: Operation) { self.operation = operation }
}

public struct Reply: Codable, Equatable {
    public var question: Question?
    public var questions: [Question]?
    public var error: String?

    public init(question: Question? = nil, questions: [Question]? = nil, error: String? = nil) {
        self.question = question
        self.questions = questions
        self.error = error
    }
}

public struct WireError: Error, CustomStringConvertible, Equatable {
    public let description: String
}

final class Connection {
    static let maxLine = 1 << 20
    private let descriptor: Int32
    private var buffer = Data()

    init(descriptor: Int32) {
        self.descriptor = descriptor
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    deinit { Darwin.close(descriptor) }

    func disconnect() { shutdown(descriptor, SHUT_RDWR) }

    func send<Value: Encodable>(_ value: Value) throws {
        var data = try JSONEncoder().encode(value)
        data.append(10)
        var sent = 0
        while sent < data.count {
            let count = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress! + sent, data.count - sent) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw WireError(description: "The connection closed.") }
            sent += count
        }
    }

    func receive<Value: Decodable>(_ type: Value.Type) throws -> Value? {
        while true {
            if let end = buffer.firstIndex(of: 10) {
                let line = Data(buffer[buffer.startIndex..<end])
                buffer = Data(buffer[(end + 1)...])
                return try JSONDecoder().decode(type, from: line)
            }
            guard buffer.count < Self.maxLine else { throw WireError(description: "The message is too long.") }
            var chunk = [UInt8](repeating: 0, count: 16384)
            let count = Darwin.read(descriptor, &chunk, chunk.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return nil }
            buffer.append(contentsOf: chunk[0..<count])
        }
    }
}

func withSocketAddress<Result>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Result) throws -> Result {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw WireError(description: "The socket path is too long: \(path)") }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
}
