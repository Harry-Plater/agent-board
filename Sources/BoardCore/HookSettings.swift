import Foundation

/// Adds and removes the Agent Board hook in Claude Code's settings (~/.claude/settings.json),
/// leaving everything else in the file as it was.
public enum HookSettings {
    /// Events the hook listens to: each tool call, the end of each turn, the end of a session
    /// (all in the background), and approval requests, which wait for the answer.
    /// PostToolUse only for the tools that wait for an answer, to see when it's given.
    static let events = ["PreToolUse", "Stop", "SessionEnd", "PermissionRequest", "PostToolUse"]
    static func matcher(_ event: String) -> String {
        event == "PostToolUse" ? StepHook.asking.joined(separator: "|") : "*"
    }
    static func waits(_ event: String) -> Bool { event == "PermissionRequest" }
    /// The end-of-turn hook stays in the background until the person answers, then wakes the session.
    static func replies(_ event: String) -> Bool { event == "Stop" }
    public static let waitForReply = "wait-for-reply"
    static let marker = "agentboard-hook"

    public enum State: Equatable { case off, on, broken }

    /// The command Claude runs. It always succeeds, so a broken hook never shows in a session.
    /// Only the approval hook keeps its output, and the end-of-turn hook its exit code: they carry the answer.
    public static func command(hookPath: String, event: String = "PreToolUse") -> String {
        let quoted = "'\(hookPath.replacingOccurrences(of: "'", with: "'\\''"))'"
        if replies(event) { return "[ -x \(quoted) ] || exit 0; exec \(quoted) \(waitForReply)" }
        return quoted + (waits(event) ? " 2>/dev/null" : " >/dev/null 2>&1") + " || true"
    }

    /// Off: no Agent Board hook. On: every event has this exact hook and it exists.
    /// Broken: some hook is there but outdated, partly removed or missing on disk.
    public static func state(_ settings: [String: Any], hookPath: String, hookExists: Bool) -> State {
        let hooks = settings["hooks"] as? [String: Any] ?? [:]
        let ours = events.map { commands(in: hooks[$0]).filter { $0.contains(marker) } }
        if ours.allSatisfy(\.isEmpty) { return .off }
        let right = zip(events, ours).allSatisfy { $1 == [command(hookPath: hookPath, event: $0)] }
        return hookExists && right ? .on : .broken
    }

    public static func adding(_ settings: [String: Any], hookPath: String) -> [String: Any] {
        var s = removing(settings)
        var hooks = s["hooks"] as? [String: Any] ?? [:]
        for e in events {
            var handler: [String: Any] = ["type": "command", "command": command(hookPath: hookPath, event: e)]
            if waits(e) { handler["timeout"] = 600 }   // it gives up long before this by itself
            else if replies(e) { handler["asyncRewake"] = true; handler["timeout"] = 86400 }
            else { handler["async"] = true; handler["timeout"] = 5 }
            hooks[e] = (hooks[e] as? [Any] ?? []) + [["matcher": matcher(e), "hooks": [handler]]]
        }
        s["hooks"] = hooks
        return s
    }

    /// Takes out only Agent Board's own handlers; other hooks stay exactly as they were.
    public static func removing(_ settings: [String: Any]) -> [String: Any] {
        var s = settings
        guard var hooks = s["hooks"] as? [String: Any] else { return s }
        for e in events {
            guard let groups = hooks[e] as? [Any] else { continue }
            let kept: [Any] = groups.compactMap { g in
                guard var group = g as? [String: Any], let hs = group["hooks"] as? [Any] else { return g }
                let left = hs.filter { !((($0 as? [String: Any])?["command"] as? String)?.contains(marker) ?? false) }
                if left.isEmpty { return nil }
                group["hooks"] = left
                return group
            }
            hooks[e] = kept.isEmpty ? nil : kept
        }
        s["hooks"] = hooks.isEmpty ? nil : hooks
        return s
    }

    static func commands(in groups: Any?) -> [String] {
        (groups as? [Any] ?? []).flatMap { g in
            ((g as? [String: Any])?["hooks"] as? [Any] ?? []).compactMap { ($0 as? [String: Any])?["command"] as? String }
        }
    }
}
