#if canImport(AppKit)
import BoardCore
import Foundation

/// A session's open pull request.
struct SessionPR: Equatable, Sendable {
    let repo: String
    let pr: PullRequest
}

/// Finds each session's pull request: the branch its folder is on, matched against the open
/// pull requests of its GitHub repo. Uses the `gh` tool, signed in as the person, so nothing
/// else ever sees the token. Runs off the main thread.
enum PullRequestWatch {
    static let gh = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first { FileManager.default.isExecutableFile(atPath: $0) }

    struct Result: Sendable {
        var prs: [String: SessionPR] = [:]       // by session id
        var merged: [String: Int] = [:]           // session id → PR number merged since last time
        var error: String?
    }

    /// `known` is the previous result, to spot pull requests that have left the open list.
    static func check(_ sessions: [(id: String, cwd: String)], known: [String: SessionPR]) -> Result {
        guard let gh else { return Result(error: "Install GitHub's gh tool to see pull requests.") }
        var out = Result()
        var places: [String: (repo: String, branch: String)] = [:]
        for s in sessions {
            guard let branch = run("/usr/bin/git", ["-C", s.cwd, "rev-parse", "--abbrev-ref", "HEAD"]),
                  let remote = run("/usr/bin/git", ["-C", s.cwd, "remote", "get-url", "origin"]),
                  let repo = PullRequests.repo(fromRemote: remote) else { continue }
            places[s.id] = (repo, branch)
        }
        for repo in Set(places.values.map(\.repo)) {
            guard let json = run(gh, ["pr", "list", "-R", repo, "--state", "open", "--limit", "100", "--json", PullRequests.fields]) else {
                out.error = "Couldn't reach GitHub for \(repo). Is gh signed in?"
                continue
            }
            let open = PullRequests.parse(Data(json.utf8))
            for (id, w) in places where w.repo == repo {
                if let pr = open.first(where: { $0.branch == w.branch }) { out.prs[id] = SessionPR(repo: repo, pr: pr) }
            }
        }
        // A pull request that is no longer open was merged or closed: ask which.
        for (id, old) in known where out.prs[id] == nil && places[id] != nil {
            if run(gh, ["pr", "view", "\(old.pr.number)", "-R", old.repo, "--json", "state", "--jq", ".state"]) == "MERGED" {
                out.merged[id] = old.pr.number
            }
        }
        return out
    }

    /// Runs a program and returns its trimmed output, or nil if it failed.
    static func run(_ exe: String, _ args: [String]) -> String? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
