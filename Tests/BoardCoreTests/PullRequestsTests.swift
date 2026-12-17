import Foundation
import Testing
@testable import BoardCore

private func run(_ name: String, _ status: String, _ conclusion: String = "") -> [String: Any] {
    ["__typename": "CheckRun", "name": name, "status": status, "conclusion": conclusion, "detailsUrl": "https://x"]
}
private func vercel(_ state: String, _ url: String = "https://vercel.com/team/app/abc") -> [String: Any] {
    ["__typename": "StatusContext", "context": "Vercel", "state": state, "targetUrl": url]
}

@Test func checksSumUp() {
    #expect(PullRequests.checks([]) == .none)
    #expect(PullRequests.checks([run("test", "COMPLETED", "SUCCESS"), run("lint", "IN_PROGRESS"), vercel("PENDING")])
            == .running(done: 1, total: 3))
    #expect(PullRequests.checks([run("test", "COMPLETED", "SUCCESS"), run("e2e", "COMPLETED", "SKIPPED"), vercel("SUCCESS")]) == .passed)
    #expect(PullRequests.checks([run("test", "COMPLETED", "FAILURE"), run("lint", "IN_PROGRESS")]) == .failed(["test"]))
}

@Test func vercelsDailyLimitIsNotAFailure() {
    let limit = vercel("FAILURE", "https://vercel.com/docs/limits?build-rate-limit")
    #expect(PullRequests.checks([run("test", "COMPLETED", "SUCCESS"), limit]) == .passed)
    #expect(PullRequests.checks([run("test", "COMPLETED", "SUCCESS"), vercel("FAILURE")]) == .failed(["Vercel"]))
}

@Test func linesReadPlainly() {
    #expect(Checks.running(done: 3, total: 5).line(12) == "PR #12 · checks 3 of 5")
    #expect(Checks.failed(["test", "lint"]).line(12) == "PR #12 · checks failed: test, lint")
    #expect(Checks.passed.line(12) == "PR #12 · ready to merge")
}

@Test func parsesGhOutput() throws {
    let json: [[String: Any]] = [["number": 7, "url": "https://github.com/o/r/pull/7", "headRefName": "feat",
                                  "statusCheckRollup": [run("test", "COMPLETED", "SUCCESS")]], ["junk": 1]]
    let prs = PullRequests.parse(try JSONSerialization.data(withJSONObject: json))
    #expect(prs == [PullRequest(number: 7, url: URL(string: "https://github.com/o/r/pull/7")!, branch: "feat", checks: .passed)])
    #expect(PullRequests.parse(Data("oops".utf8)).isEmpty)
}

@Test func onlyGitHubRemotesHaveARepo() {
    #expect(PullRequests.repo(fromRemote: "https://github.com/o/r.git\n") == "o/r")
    #expect(PullRequests.repo(fromRemote: "git@github.com:o/r.git") == "o/r")
    #expect(PullRequests.repo(fromRemote: "https://gitlab.com/o/r") == nil)
}
