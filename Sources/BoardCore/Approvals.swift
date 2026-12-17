import Foundation

/// A tool call waiting for the person's yes or no, as the panel shows it.
public struct ApprovalRequest: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let sessionId: String
    public let tool: String
    public let detail: String          // the exact command, file path or input, so it can be judged
    public let canAlways: Bool         // Claude offered a "don't ask again" rule
    public let created: Date
}

/// The person's answer, written by the panel only when they click.
public enum ApprovalAnswer: String, Sendable { case allow, always, deny }

public enum Approvals {
    /// How long the panel holds a request before handing it back to Claude's own prompt.
    public static let wait: TimeInterval = 30
    /// The panel counts as running if it touched its heartbeat this recently.
    static let alive: TimeInterval = 3

    public static var folder: URL { StepStore.folder.deletingLastPathComponent().appendingPathComponent("requests") }
    static func heartbeat(_ f: URL) -> URL { f.appendingPathComponent("panel-running") }
    static func answerFile(_ id: String, _ f: URL) -> URL { f.appendingPathComponent(id + ".answer") }
    static func requestFile(_ id: String, _ f: URL) -> URL { f.appendingPathComponent(id + ".json") }

    /// What to show for a tool call: the full command or path, otherwise the input as JSON.
    public static func detail(tool: String, input: [String: Any]) -> String {
        if let c = input["command"] as? String { return c }
        if let p = (input["file_path"] ?? input["notebook_path"] ?? input["url"]) as? String { return p }
        let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .withoutEscapingSlashes])
        let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        return text.count > 2000 ? String(text.prefix(1999)) + "…" : text
    }

    /// The JSON Claude Code reads from the hook's output.
    public static func output(_ answer: ApprovalAnswer, suggestions: Any?) -> [String: Any] {
        var decision: [String: Any] = ["behavior": answer == .deny ? "deny" : "allow"]
        if answer == .deny { decision["message"] = "Denied from Agent Board." }
        if answer == .always, let s = suggestions as? [Any], !s.isEmpty { decision["updatedPermissions"] = s }
        return ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]]
    }

    /// Runs inside the hook for a PermissionRequest event. Shows the request on the panel and
    /// waits for a click. Returns the output to print, or nil to fall back to Claude's own prompt:
    /// when the panel isn't running, the wait runs out, or anything is wrong.
    public static func ask(_ event: [String: Any], in f: URL = folder, wait: TimeInterval = wait,
                           now: () -> Date = Date.init) -> [String: Any]? {
        guard let session = event["session_id"] as? String, StepHook.fileName(session) != nil,
              let tool = event["tool_name"] as? String,
              // Question cards ask for their own permission first; those belong in the session,
              // where the person answers them, so never hold them on the panel.
              !StepHook.asking.contains(tool),
              let beat = (try? FileManager.default.attributesOfItem(atPath: heartbeat(f).path))?[.modificationDate] as? Date,
              now().timeIntervalSince(beat) < alive else { return nil }
        let input = event["tool_input"] as? [String: Any] ?? [:]
        let suggestions = event["permission_suggestions"]
        let req = ApprovalRequest(id: UUID().uuidString, sessionId: session, tool: tool,
                                  detail: detail(tool: tool, input: input),
                                  canAlways: !((suggestions as? [Any])?.isEmpty ?? true), created: now())
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(req),
              (try? data.write(to: requestFile(req.id, f), options: .atomic)) != nil else { return nil }
        defer {
            try? FileManager.default.removeItem(at: requestFile(req.id, f))
            try? FileManager.default.removeItem(at: answerFile(req.id, f))
        }
        let end = now().addingTimeInterval(wait)
        while now() < end {
            if let text = try? String(contentsOf: answerFile(req.id, f), encoding: .utf8),
               let answer = ApprovalAnswer(rawValue: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                if answer == .always && !req.canAlways { return output(.allow, suggestions: nil) }
                return output(answer, suggestions: suggestions)
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return nil
    }

    // MARK: The panel's side

    public static func touchHeartbeat(in f: URL = folder) {
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        try? Data().write(to: heartbeat(f))
    }

    /// Requests still waiting, oldest first. Leftovers from a hook that was killed are removed.
    public static func pending(in f: URL = folder, now: Date = Date()) -> [ApprovalRequest] {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: f, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { url in
            guard let r = (try? Data(contentsOf: url)).flatMap({ try? dec.decode(ApprovalRequest.self, from: $0) }) else { return nil }
            if now.timeIntervalSince(r.created) > wait + 10 { try? FileManager.default.removeItem(at: url); return nil }
            return r
        }.sorted { $0.created < $1.created }
    }

    /// Records the person's click for the waiting hook to pick up.
    public static func answer(_ id: String, _ a: ApprovalAnswer, in f: URL = folder) throws {
        guard UUID(uuidString: id) != nil else { throw CocoaError(.fileWriteInvalidFileName) }
        try a.rawValue.write(to: answerFile(id, f), atomically: true, encoding: .utf8)
    }
}
