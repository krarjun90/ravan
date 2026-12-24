import Foundation

public struct Question: Codable, Equatable, Identifiable {
    public enum Status: String, Codable {
        case waiting, answered, withdrawn, gone, expired
    }

    public var id: Int
    public var text: String
    public var choices: [String]
    public var agent: String
    public var project: String
    public var session: String?
    public var createdAt: Date
    public var deadline: Date?
    public var defaultAnswer: String?
    public var status: Status = .waiting
    public var answer: String?
    public var reason: String?
    public var closedAt: Date?
    public var owner: String?
    public var ownerProcess: Int32?
    public var isRead: Bool?

    public var source: String { project.isEmpty ? agent : "\(agent), \(project)" }

    public var outcome: String {
        switch status {
        case .waiting: "Waiting for you"
        case .answered: "You: \(answer ?? "")"
        case .withdrawn: reason.map { "Cleared by the agent: \($0)" } ?? "Cleared by the agent"
        case .gone: "Agent is gone"
        case .expired: "No answer in time. The agent used: \(answer ?? "")"
        }
    }
}

public struct Page<Item> {
    public static var size: Int { 5 }
    public let items: [Item]
    public let index: Int
    public let total: Int

    public init(items: [Item], index: Int, total: Int) {
        self.items = items
        self.index = index
        self.total = total
    }

    public init(of all: [Item], index: Int) {
        let last = max(0, (all.count - 1) / Self.size)
        let index = min(max(0, index), last)
        self.init(items: Array(all.dropFirst(index * Self.size).prefix(Self.size)), index: index, total: all.count)
    }

    public var hasNewer: Bool { index > 0 }
    public var hasOlder: Bool { (index + 1) * Self.size < total }
    public var needsPager: Bool { total > Self.size }
    public var label: String { "\(index * Self.size + 1) to \(index * Self.size + items.count) of \(total)" }
}

public func countLabel(_ count: Int) -> String {
    count == 0 ? "" : count > 9 ? "9+" : String(count)
}
