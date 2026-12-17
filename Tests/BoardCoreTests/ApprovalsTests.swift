import Foundation
import Testing
@testable import BoardCore

private func tempDir() -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}
private func request(suggestions: [Any]? = nil) -> [String: Any] {
    var e: [String: Any] = ["session_id": "s1", "hook_event_name": "PermissionRequest", "tool_name": "Bash",
                            "tool_input": ["command": "git push", "description": "Push"]]
    if let suggestions { e["permission_suggestions"] = suggestions }
    return e
}
private func decision(_ out: [String: Any]?) -> [String: Any]? {
    (out?["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any]
}

/// Runs the hook's wait on another thread and answers it the way the panel does.
private func askAndAnswer(_ a: ApprovalAnswer?, event: [String: Any] = request()) -> [String: Any]? {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    Approvals.touchHeartbeat(in: dir)
    nonisolated(unsafe) var out: [String: Any]?
    let done = DispatchSemaphore(value: 0)
    nonisolated(unsafe) let e = event   // Linux's Thread wants a Sendable closure
    Thread { out = Approvals.ask(e, in: dir, wait: 2); done.signal() }.start()
    var waited = 0
    while Approvals.pending(in: dir).isEmpty && waited < 50 { Thread.sleep(forTimeInterval: 0.02); waited += 1 }
    let req = Approvals.pending(in: dir).first
    #expect(req?.detail == "git push" && req?.tool == "Bash" && req?.sessionId == "s1")
    if let a, let req { try? Approvals.answer(req.id, a, in: dir) }
    done.wait()
    #expect(Approvals.pending(in: dir).isEmpty)   // the hook tidies up after itself
    return out
}

@Test func approveAndDenyReachClaude() {
    #expect(decision(askAndAnswer(.allow))?["behavior"] as? String == "allow")
    let deny = decision(askAndAnswer(.deny))
    #expect(deny?["behavior"] as? String == "deny" && deny?["message"] != nil)
}

@Test func alwaysAllowPassesClaudesOwnRule() {
    let rule: [String: Any] = ["type": "addRules", "behavior": "allow", "destination": "localSettings"]
    let d = decision(askAndAnswer(.always, event: request(suggestions: [rule])))
    #expect(d?["behavior"] as? String == "allow" && (d?["updatedPermissions"] as? [Any])?.count == 1)
    // Without a rule from Claude, "always" is only a one-off approval.
    #expect(decision(askAndAnswer(.always))?["updatedPermissions"] == nil)
}

@Test func noClickHandsBackToClaudesPrompt() {
    #expect(askAndAnswer(nil) == nil)
}

@Test func panelNotRunningMeansNoWait() {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let start = Date()
    #expect(Approvals.ask(request(), in: dir, wait: 5) == nil)
    Approvals.touchHeartbeat(in: dir)
    #expect(Approvals.ask(request(), in: dir, wait: 5, now: { Date().addingTimeInterval(10) }) == nil)
    #expect(Date().timeIntervalSince(start) < 1)
}

@Test func detailShowsTheExactRequest() {
    #expect(Approvals.detail(tool: "Write", input: ["file_path": "/a/b.swift", "content": "x"]) == "/a/b.swift")
    #expect(Approvals.detail(tool: "mcp__x__y", input: ["q": "hi"]) == #"{"q":"hi"}"#)
}

@Test func onlyRealRequestIdsCanBeAnswered() {
    #expect(throws: (any Error).self) { try Approvals.answer("../../x", .allow, in: tempDir()) }
}

@Test func approvalHookKeepsItsOutputAndWaits() {
    let path = "/A/agentboard-hook"
    #expect(HookSettings.command(hookPath: path, event: "PermissionRequest") == "'/A/agentboard-hook' 2>/dev/null || true")
    let s = HookSettings.adding([:], hookPath: path)
    let group = ((s["hooks"] as! [String: Any])["PermissionRequest"] as! [[String: Any]])[0]
    let handler = (group["hooks"] as! [[String: Any]])[0]
    #expect(handler["async"] == nil && handler["timeout"] as? Int == 40)
    // A hook switched on before approvals existed shows as needing "Turn back on".
    var old = s; var hooks = old["hooks"] as! [String: Any]; hooks["PermissionRequest"] = nil; old["hooks"] = hooks
    #expect(HookSettings.state(old, hookPath: path, hookExists: true) == .broken)
}

@Test func questionCardsAreNeverHeldOnThePanel() {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    Approvals.touchHeartbeat(in: dir)
    for tool in ["AskUserQuestion", "ExitPlanMode"] {
        var e = request(); e["tool_name"] = tool
        #expect(Approvals.ask(e, in: dir, wait: 5) == nil)
    }
    #expect(Approvals.pending(in: dir).isEmpty)
}
