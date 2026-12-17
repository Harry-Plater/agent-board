import Foundation

/// Adds and removes the Agent Board hook in Claude Code's settings (~/.claude/settings.json),
/// leaving everything else in the file as it was.
public enum HookSettings {
    /// Events the hook listens to: each tool call, the end of each turn, and the end of a session.
    static let events = ["PreToolUse", "Stop", "SessionEnd"]
    static let marker = "agentboard-hook"

    public enum State: Equatable { case off, on, broken }

    /// The command Claude runs. It always succeeds, so a broken hook never shows in a session.
    public static func command(hookPath: String) -> String {
        "'\(hookPath.replacingOccurrences(of: "'", with: "'\\''"))' >/dev/null 2>&1 || true"
    }

    /// Off: no Agent Board hook. On: every event has this exact hook and it exists.
    /// Broken: some hook is there but outdated, partly removed or missing on disk.
    public static func state(_ settings: [String: Any], hookPath: String, hookExists: Bool) -> State {
        let hooks = settings["hooks"] as? [String: Any] ?? [:]
        let ours = events.map { commands(in: hooks[$0]).filter { $0.contains(marker) } }
        if ours.allSatisfy(\.isEmpty) { return .off }
        let want = command(hookPath: hookPath)
        return hookExists && ours.allSatisfy({ $0 == [want] }) ? .on : .broken
    }

    public static func adding(_ settings: [String: Any], hookPath: String) -> [String: Any] {
        var s = removing(settings)
        var hooks = s["hooks"] as? [String: Any] ?? [:]
        let entry: [String: Any] = ["matcher": "*", "hooks": [[
            "type": "command", "command": command(hookPath: hookPath), "async": true, "timeout": 5,
        ]]]
        for e in events { hooks[e] = (hooks[e] as? [Any] ?? []) + [entry] }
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
