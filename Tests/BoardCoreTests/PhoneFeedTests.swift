import Foundation
import Testing
@testable import BoardCore

private func s(_ n: String, busy: Bool) -> Session {
    Session(pid: 1, sessionId: n, name: n, cwd: "/p/Shop", busy: busy, hostSessionId: nil)
}

@Test func feedPutsWhoNeedsYouFirstAndCountsTheRestAsIdle() throws {
    let plan = Steps(plan: [PlanItem("A", "completed"), PlanItem("B", "in_progress")], action: "Editing x.swift")
    let pr = (number: 9, checks: Checks.failed(["test"]), url: URL(string: "https://github.com/o/r/pull/9")!)
    let feed = PhoneFeed.build([
        .init(session: s("busy", busy: true), steps: plan, approval: false, pr: nil),
        .init(session: s("asks", busy: false), steps: Steps(reply: "Merge it?"), approval: false, pr: nil),
        .init(session: s("ci", busy: false), steps: nil, approval: false, pr: pr),
        .init(session: s("quiet", busy: false), steps: nil, approval: false, pr: nil),
        .init(session: s("perm", busy: true), steps: nil, approval: true, pr: nil),
    ], now: Date(timeIntervalSince1970: 1))
    #expect(feed.items.map(\.name) == ["asks", "perm", "busy", "ci"])
    #expect(feed.idle == 1 && feed.updated == 1000)
    #expect(feed.items[0].why == "Waiting for your reply" && feed.items[1].why == "Needs approval")
    #expect(feed.items[2].step == "B" && feed.items[2].done == 1 && feed.items[2].total == 2)
    #expect(feed.items[3].pr?.status == "failed" && feed.items[3].state == "pr")
    // Only what the panel shows: no action, command or question text.
    let body = String(decoding: try PhoneFeed.gistPatch(feed), as: UTF8.self)
    #expect(!body.contains("Editing") && !body.contains("Merge it?"))
    #expect(body.contains("board.json"))
}
