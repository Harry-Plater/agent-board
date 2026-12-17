import Foundation

/// One live Claude Code session, read from ~/.claude/sessions/<pid>.json.
public struct Session: Equatable, Sendable, Identifiable {
    public var id: String { sessionId }
    public let pid: Int32
    public let sessionId: String
    public let name: String
    public let cwd: String
    public let busy: Bool
    public let hostSessionId: String?

    /// The project a session belongs to: the folder it runs in, with any
    /// `.claude/worktrees/<name>` part removed, so all worktrees group together.
    public var project: String {
        let root = cwd.components(separatedBy: "/.claude/worktrees/").first ?? cwd
        let name = (root as NSString).lastPathComponent
        return name.isEmpty || root == NSHomeDirectory() ? "Other" : name
    }

    /// The link that opens this session in the Claude app.
    public var openURL: URL {
        if let host = hostSessionId, !host.isEmpty {
            return URL(string: "claude://code/\(host)")!
        }
        return URL(string: "claude://code/continue?session=\(sessionId)")!
    }
}

private struct RawSession: Decodable {
    let pid: Int32
    let sessionId: String
    let cwd: String
    let name: String?
    let status: String?
    let hostSessionId: String?
}

public enum SessionReader {
    /// Parses one session file. Returns nil for anything that isn't a session.
    public static func parse(_ data: Data) -> Session? {
        guard let raw = try? JSONDecoder().decode(RawSession.self, from: data) else { return nil }
        let fallback = (raw.cwd as NSString).lastPathComponent
        return Session(pid: raw.pid, sessionId: raw.sessionId,
                       name: (raw.name?.isEmpty == false ? raw.name! : fallback),
                       cwd: raw.cwd, busy: raw.status == "busy", hostSessionId: raw.hostSessionId)
    }

    /// Reads every session in the folder whose process is still running.
    public static func read(folder: URL, isAlive: (Int32) -> Bool = { kill($0, 0) == 0 }) -> [Session] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? Data(contentsOf: $0) }
            .compactMap(parse)
            .filter { isAlive($0.pid) }
    }
}

public struct ProjectGroup: Equatable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let working: [Session]
    public let idle: [Session]
}

/// Groups sessions into projects: projects with work going on first, then by name.
/// Sessions waiting for the person count as working (Claude reports them as idle) and come first.
/// Otherwise sessions sort by name.
public func group(_ sessions: [Session], waiting: Set<String> = []) -> [ProjectGroup] {
    let byName = { (a: Session, b: Session) in
        let wa = waiting.contains(a.sessionId), wb = waiting.contains(b.sessionId)
        return wa != wb ? wa : a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
    let active = { (s: Session) in s.busy || waiting.contains(s.sessionId) }
    return Dictionary(grouping: sessions, by: \.project)
        .map { ProjectGroup(name: $0.key,
                            working: $0.value.filter(active).sorted(by: byName),
                            idle: $0.value.filter { !active($0) }.sorted(by: byName)) }
        .sorted { a, b in
            if a.working.isEmpty != b.working.isEmpty { return !a.working.isEmpty }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
}
