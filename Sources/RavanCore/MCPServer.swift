import Foundation

public final class MCPServer {
    public static let instructions = """
    Ravan shows a question to the human as a macOS notification and brings back the answer.
    Use it when you need a decision, an approval or a missing fact from the human and cannot continue without it.
    1. Call ask. Put the choice you suggest first. The human can always type another answer.
    2. Always call wait with the returned id in the same turn. Without wait, nobody reads the answer. If the wait moves to the background, end your turn. You continue when the answer arrives.
    3. If wait returns the status "waiting", call wait again.
    4. If you no longer need the answer, call withdraw with a short reason.
    Write the question so that a person who does not see your session can answer it.
    Never put secrets, card numbers or customer data in a question.
    """

    private let session: AgentSession
    private let project: String
    private let output: (Data) -> Void
    private var agent = "Agent"
    private let cancelledLock = NSLock()
    private var cancelled: Set<String> = []

    public init(session: AgentSession, project: String, output: @escaping (Data) -> Void) {
        self.session = session
        self.project = project
        let lock = NSLock()
        self.output = { data in lock.withLock { output(data) } }
    }

    public func receive(_ line: Data) {
        guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else {
            return respond(NSNull(), error: (-32700, "The message is not valid JSON."))
        }
        let params = message["params"] as? [String: Any] ?? [:]
        if message["method"] as? String == "notifications/cancelled", let request = params["requestId"] {
            _ = cancelledLock.withLock { cancelled.insert("\(request)") }
        }
        guard let id = message["id"], let method = message["method"] as? String else { return }
        switch method {
        case "initialize":
            agent = Self.agentName((params["clientInfo"] as? [String: Any])?["name"] as? String)
            respond(id, result: [
                "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "ravan", "version": Version.installed?.description ?? "0"],
                "instructions": Self.instructions
            ])
        case "ping":
            respond(id, result: [:])
        case "tools/list":
            respond(id, result: ["tools": Self.tools])
        case "tools/call":
            Thread.detachNewThread { [self] in
                let isCancelled = { [self] in cancelledLock.withLock { cancelled.contains("\(id)") } }
                do {
                    let question = try call(params["name"] as? String ?? "", params["arguments"] as? [String: Any] ?? [:], isCancelled)
                    if isCancelled() { return }
                    respond(id, tool: Self.summary(question), isError: false)
                    if question.status != .waiting { session.markRead(question.id) }
                } catch {
                    if isCancelled() { return }
                    respond(id, tool: ["error": "\(error)"], isError: true)
                }
            }
        default:
            respond(id, error: (-32601, "Unknown method: \(method)"))
        }
    }

    static func agentName(_ client: String?) -> String {
        guard let client, !client.isEmpty else { return "Agent" }
        let lower = client.lowercased()
        for name in ["Claude", "Codex", "Cursor", "Gemini"] where lower.contains(name.lowercased()) { return name }
        return client
    }

    private func call(_ name: String, _ arguments: [String: Any], _ isCancelled: () -> Bool) throws -> Question {
        switch name {
        case "ask":
            let minutes = (arguments["deadline_minutes"] as? NSNumber)?.doubleValue
            return try session.ask(arguments["question"] as? String ?? "", choices: arguments["choices"] as? [String] ?? [],
                                           agent: agent, project: project, deadlineSeconds: minutes.map { $0 * 60 },
                                           defaultAnswer: arguments["default_answer"] as? String)
        case "wait":
            return try session.wait(try id(arguments), isCancelled: isCancelled)
        case "withdraw":
            return try session.withdraw(try id(arguments), reason: arguments["reason"] as? String)
        default:
            throw WireError(description: "Unknown tool: \(name)")
        }
    }

    private func id(_ arguments: [String: Any]) throws -> Int {
        guard let id = (arguments["id"] as? NSNumber)?.intValue else { throw WireError(description: "The question id is missing.") }
        return id
    }

    public static func summary(_ question: Question) -> [String: Any] {
        var result: [String: Any] = ["id": question.id, "status": question.status.rawValue]
        if let answer = question.answer { result["answer"] = answer }
        return result
    }

    private func respond(_ id: Any, tool: [String: Any], isError: Bool) {
        let text = String(decoding: (try? JSONSerialization.data(withJSONObject: tool, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
        respond(id, result: ["content": [["type": "text", "text": text]], "isError": isError])
    }

    private func respond(_ id: Any, result: [String: Any]) { write(["jsonrpc": "2.0", "id": id, "result": result]) }

    private func respond(_ id: Any, error: (Int, String)) {
        write(["jsonrpc": "2.0", "id": id, "error": ["code": error.0, "message": error.1]])
    }

    private func write(_ message: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(10)
        output(data)
    }

    static let tools: [[String: Any]] = [
        tool("ask", "Ask the human a question. Returns the question id at once. Always call wait with that id before you end the turn, or the answer is not read.", required: ["question"], [
            "question": ["type": "string", "description": "The question, complete enough to answer without seeing your session."],
            "choices": ["type": "array", "items": ["type": "string"], "maxItems": Broker.maxChoices, "description": "Short answers to pick from, the suggested one first. Leave out for an open question."],
            "deadline_minutes": ["type": "number", "description": "Optional. After this time the default answer is used. Needs default_answer."],
            "default_answer": ["type": "string", "description": "The answer you use if the deadline passes. Needs deadline_minutes."]
        ]),
        tool("wait", "Wait for the answer. Status is answered, waiting (call wait again), withdrawn, expired (answer holds your default) or gone.", required: ["id"], [
            "id": ["type": "integer", "description": "The id that ask returned."]
        ]),
        tool("withdraw", "Take back a question you no longer need answered. If the human answered first, you get the answer.", required: ["id"], [
            "id": ["type": "integer", "description": "The id that ask returned."],
            "reason": ["type": "string", "description": "Why, in a few words. The human sees it in the history."]
        ])
    ]

    private static func tool(_ name: String, _ description: String, required: [String], _ properties: [String: Any]) -> [String: Any] {
        ["name": name, "description": description, "inputSchema": ["type": "object", "properties": properties, "required": required] as [String: Any]]
    }
}
