import Foundation

/// The small status file the iPhone widget reads. It holds only what the panel shows at a
/// glance: session names, their state, step and progress, and pull request checks.
/// Never commands, file contents, messages or approval details.
public enum PhoneFeed {
    public struct Item: Codable, Equatable, Sendable {
        public var name: String
        public var project: String
        public var state: String          // "waiting", "working" or "pr" (idle with an open pull request)
        public var why: String?           // what it waits for: "Needs approval", "Waiting for you", "Waiting for your reply"
        public var step: String?
        public var done: Int
        public var total: Int
        public var pr: PR?
    }
    public struct PR: Codable, Equatable, Sendable {
        public var number: Int
        public var status: String         // "running", "failed", "passed" or "none"
        public var line: String
        public var url: String
    }
    public struct Feed: Codable, Equatable, Sendable {
        public var updated: Double        // ms since 1970
        public var idle: Int
        public var items: [Item]
    }

    public struct Input {
        public var session: Session
        public var steps: Steps?
        public var approval: Bool
        public var pr: (number: Int, checks: Checks, url: URL)?
        public init(session: Session, steps: Steps?, approval: Bool, pr: (number: Int, checks: Checks, url: URL)?) {
            self.session = session; self.steps = steps; self.approval = approval; self.pr = pr
        }
    }

    /// Sessions that need the person come first, then working ones, then ones waiting on checks.
    public static func build(_ inputs: [Input], now: Date) -> Feed {
        var items: [Item] = []
        var idle = 0
        for i in inputs {
            let s = i.session, st = i.steps
            let why: String? = i.approval ? "Needs approval"
                : st?.question != nil ? "Waiting for you"
                : (!s.busy && st?.reply != nil) ? "Waiting for your reply" : nil
            let state = why != nil ? "waiting" : s.busy ? "working" : i.pr != nil ? "pr" : nil
            guard let state else { idle += 1; continue }
            let pr = i.pr.map { p -> PR in
                let status: String
                switch p.checks {
                case .running: status = "running"
                case .failed: status = "failed"
                case .passed: status = "passed"
                case .none: status = "none"
                }
                return PR(number: p.number, status: status, line: p.checks.line(p.number), url: p.url.absoluteString)
            }
            items.append(Item(name: s.name, project: s.project, state: state, why: why,
                              step: s.busy ? st?.current : nil, done: st?.done ?? 0, total: st?.plan.count ?? 0, pr: pr))
        }
        let rank = ["waiting": 0, "working": 1, "pr": 2]
        items.sort { (rank[$0.state]!, $0.name) < (rank[$1.state]!, $1.name) }
        return Feed(updated: (now.timeIntervalSince1970 * 1000).rounded(), idle: idle, items: Array(items.prefix(30)))
    }

    /// The body of a GitHub "update gist" request that sets board.json.
    public static func gistPatch(_ feed: Feed) throws -> Data {
        let enc = JSONEncoder(); enc.outputFormatting = .sortedKeys
        let content = String(decoding: try enc.encode(feed), as: UTF8.self)
        return try JSONSerialization.data(withJSONObject: ["files": ["board.json": ["content": content]]])
    }
}
