import Foundation

/// An open pull request and where its checks are up to, from `gh pr list --json`.
public struct PullRequest: Equatable, Sendable {
    public let number: Int
    public let url: URL
    public let branch: String
    public let checks: Checks
}

public enum Checks: Equatable, Sendable {
    case none
    case running(done: Int, total: Int)
    case failed([String])
    case passed

    /// The short line shown on the session's row.
    public func line(_ number: Int) -> String {
        switch self {
        case .none: return "PR #\(number)"
        case let .running(done, total): return "PR #\(number) · checks \(done) of \(total)"
        case let .failed(names): return "PR #\(number) · checks failed: " + names.joined(separator: ", ")
        case .passed: return "PR #\(number) · ready to merge"
        }
    }
}

public enum PullRequests {
    /// The fields asked of `gh pr list`.
    public static let fields = "number,url,headRefName,statusCheckRollup"

    public static func parse(_ data: Data) -> [PullRequest] {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        return list.compactMap { p in
            guard let n = p["number"] as? Int, let u = (p["url"] as? String).flatMap(URL.init(string:)),
                  let b = p["headRefName"] as? String else { return nil }
            return PullRequest(number: n, url: u, branch: b, checks: checks(p["statusCheckRollup"] as? [[String: Any]] ?? []))
        }
    }

    /// Sums up a PR's checks. A Vercel preview refused by Vercel's free-plan build limit
    /// says nothing about the code, so it counts as passed (the same rule as the merge script).
    static func checks(_ rollup: [[String: Any]]) -> Checks {
        guard !rollup.isEmpty else { return .none }
        var done = 0
        var failed: [String] = []
        for c in rollup {
            let name = (c["name"] ?? c["context"]) as? String ?? "check"
            let url = (c["detailsUrl"] ?? c["targetUrl"]) as? String ?? ""
            // A check run has a status and a conclusion; an older status context has one state.
            let state = ((c["conclusion"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (c["status"] as? String == "COMPLETED" ? "SUCCESS" : nil)
                ?? (c["state"] as? String) ?? "PENDING").uppercased()
            if ["PENDING", "EXPECTED", "QUEUED", "IN_PROGRESS", "WAITING", "REQUESTED"].contains(state) { continue }
            done += 1
            let bad = ["FAILURE", "ERROR", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE"].contains(state)
            if bad && !(name == "Vercel" && url.contains("build-rate-limit")) { failed.append(name) }
        }
        if !failed.isEmpty { return .failed(failed) }
        return done == rollup.count ? .passed : .running(done: done, total: rollup.count)
    }

    /// "owner/name" from a GitHub remote address, or nil for any other host.
    public static func repo(fromRemote remote: String) -> String? {
        let r = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://github.com/", "git@github.com:", "ssh://git@github.com/"] where r.hasPrefix(prefix) {
            var path = String(r.dropFirst(prefix.count))
            if path.hasSuffix(".git") { path.removeLast(4) }
            let parts = path.split(separator: "/")
            return parts.count == 2 ? path : nil
        }
        return nil
    }
}
