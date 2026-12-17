import Foundation

/// One step of a session's task list.
public struct PlanItem: Codable, Equatable, Sendable {
    public var text: String
    public var status: String   // "pending", "in_progress" or "completed"
    public init(_ text: String, _ status: String) { self.text = text; self.status = status }
}

/// What the hook knows about one session: its task list and what it is doing right now.
/// Only step names and a short action are kept: never file contents, commands or messages.
public struct Steps: Codable, Equatable, Sendable {
    public var plan: [PlanItem] = []
    public var action: String?
    /// Set while Claude waits for the person to answer a question card or approve a plan.
    public var question: String?
    /// The question a finished turn ended on ("Shall I merge it?"), waiting for a reply.
    public var reply: String?
    /// Names that question while its hook is waiting, so an answer can only go to the question it was for.
    public var replyId: String?
    public init(plan: [PlanItem] = [], action: String? = nil, question: String? = nil, reply: String? = nil) {
        self.plan = plan; self.action = action; self.question = question; self.reply = reply
    }

    public var done: Int { plan.filter { $0.status == "completed" }.count }
    public var current: String? { plan.first { $0.status == "in_progress" }?.text }
}

public enum StepHook {
    /// Applies one hook event (the JSON Claude Code sends on stdin) to a session's steps.
    public static func apply(_ event: [String: Any], to old: Steps) -> Steps {
        var s = old
        let kind = event["hook_event_name"] as? String
        if kind == "PostToolUse" { s.question = nil; return s }   // the question was answered
        guard kind == "PreToolUse", let tool = event["tool_name"] as? String else {
            s.action = nil; s.question = nil   // Stop and anything else: the turn is over
            s.reply = kind == "Stop" ? endingQuestion(event["last_assistant_message"] as? String) : nil
            return s
        }
        s.reply = nil
        let input = event["tool_input"] as? [String: Any] ?? [:]
        if let q = question(tool: tool, input: input) { s.question = q; return s }
        if let plan = plan(tool: tool, input: input, old: s.plan) { s.plan = plan }
        else { s.action = action(tool: tool, input: input) }
        return s
    }

    /// The last line of a message, if it is a question. Only that line is kept.
    static func endingQuestion(_ message: String?) -> String? {
        let last = message?.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty }
        guard let q = last?.trimmingCharacters(in: CharacterSet(charactersIn: "*_` ")), q.hasSuffix("?") else { return nil }
        return short(q, 400)
    }

    /// Tools that wait for the person to answer in the session.
    static let asking = ["AskUserQuestion", "ExitPlanMode"]

    /// What Claude is asking, for tools that wait for the person; nil for any other tool.
    static func question(tool: String, input: [String: Any]) -> String? {
        switch tool {
        case "AskUserQuestion":
            let first = (input["questions"] as? [[String: Any]])?.first?["question"] as? String
            return short(first ?? "A question for you", 200)
        case "ExitPlanMode": return "Approve the plan?"
        default: return nil
        }
    }

    /// A new task list when the tool is a task-list tool, else nil.
    static func plan(tool: String, input: [String: Any], old: [PlanItem]) -> [PlanItem]? {
        if tool == "TodoWrite", let todos = input["todos"] as? [[String: Any]] {
            return todos.compactMap { t in
                (t["content"] as? String).map { PlanItem(short($0, 80), t["status"] as? String ?? "pending") }
            }
        }
        guard tool.hasSuffix("__update_plan") else { return nil }
        if let items = input["items"] as? [[String: Any]] {
            return items.compactMap { t in
                (t["content"] as? String).map { PlanItem(short($0, 80), t["status"] as? String ?? "pending") }
            }
        }
        var p = old
        // Steps are numbered from 1 in the tool's own calls.
        func set(_ n: Int, _ status: String) { if p.indices.contains(n - 1) { p[n - 1].status = status } }
        if input["advance"] as? Bool == true {
            let i = p.firstIndex { $0.status == "in_progress" }
            if let i { p[i].status = "completed" }
            if let next = p.indices.first(where: { $0 > (i ?? -1) && p[$0].status == "pending" }) {
                p[next].status = "in_progress"
            }
        }
        (input["done"] as? [Int])?.forEach { set($0, "completed") }
        if let n = input["start"] as? Int { set(n, "in_progress") }
        return p
    }

    /// A short, safe description of a tool call. Only file names, never paths, contents or commands.
    static func action(tool: String, input: [String: Any]) -> String {
        let file = ((input["file_path"] ?? input["notebook_path"]) as? String).map { ($0 as NSString).lastPathComponent }
        switch tool {
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "Editing " + (file ?? "a file")
        case "Read": return "Reading " + (file ?? "a file")
        case "Bash": return short(input["description"] as? String ?? "Running a command", 60)
        case "Grep", "Glob": return "Searching the code"
        case "WebFetch", "WebSearch": return "Searching the web"
        case "Agent", "Task": return "Working with a helper"
        default: return tool.hasPrefix("mcp__") ? "Using a connector" : "Using " + tool
        }
    }

    static func short(_ s: String, _ n: Int) -> String {
        let line = s.split(separator: "\n").first.map(String.init) ?? ""
        return line.count > n ? String(line.prefix(n - 1)) + "…" : line
    }

    /// A session id that is safe to use as a file name, or nil.
    public static func fileName(_ sessionId: String?) -> String? {
        guard let id = sessionId, !id.isEmpty, id.count <= 100,
              id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
        return id + ".json"
    }
}

public enum StepStore {
    /// Where the hook writes and the panel reads: ~/Library/Application Support/AgentBoard/steps
    public static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AgentBoard/steps")
    }

    public static func read(_ sessionId: String, in folder: URL = folder) -> Steps? {
        guard let name = StepHook.fileName(sessionId),
              let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(Steps.self, from: data)
    }

    /// Runs the hook: reads the event from stdin data, updates that session's file.
    /// Never throws: a broken hook must never get in a session's way.
    /// With `canReply`, a turn that ends on a question gets an id, returned so the hook can wait for the answer.
    @discardableResult
    public static func handle(_ data: Data, canReply: Bool = false, in folder: URL = folder) -> String? {
        guard let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let name = StepHook.fileName(event["session_id"] as? String) else { return nil }
        let file = folder.appendingPathComponent(name)
        if (event["hook_event_name"] as? String) == "SessionEnd" {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        // Several hooks for one session can run at once (parallel tool calls): take turns.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let lock = open(folder.appendingPathComponent(".lock").path, O_CREAT | O_RDWR, 0o600)
        if lock >= 0 { flock(lock, LOCK_EX) }
        defer { if lock >= 0 { close(lock) } }
        let old = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Steps.self, from: $0) } ?? Steps()
        var new = StepHook.apply(event, to: old)
        new.replyId = canReply && new.reply != nil ? UUID().uuidString : nil
        guard new != old || !FileManager.default.fileExists(atPath: file.path) else { return nil }
        guard (try? JSONEncoder().encode(new).write(to: file, options: .atomic)) != nil else { return nil }
        return new.replyId
    }
}
