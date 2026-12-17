import Foundation
import Testing
@testable import BoardCore

private func pre(_ tool: String, _ input: [String: Any], id: String = "s1") -> [String: Any] {
    ["session_id": id, "hook_event_name": "PreToolUse", "tool_name": tool, "tool_input": input]
}
private var three: [String: Any] { ["items": [
    ["content": "Read", "status": "in_progress"], ["content": "Build", "status": "pending"],
    ["content": "Test", "status": "pending"]]] }

@Test func planListReplacesAndAdvances() {
    var s = StepHook.apply(pre("mcp__ccd_turn__update_plan", three), to: Steps())
    #expect(s.plan.count == 3 && s.done == 0 && s.current == "Read")
    s = StepHook.apply(pre("mcp__ccd_turn__update_plan", ["advance": true]), to: s)
    #expect(s.done == 1 && s.current == "Build")
    s = StepHook.apply(pre("mcp__ccd_turn__update_plan", ["done": [2], "start": 3]), to: s)
    #expect(s.done == 2 && s.current == "Test")
    // Advancing past the end, or out-of-range numbers, never crash.
    s = StepHook.apply(pre("mcp__ccd_turn__update_plan", ["advance": true, "done": [9], "start": 0]), to: s)
    #expect(s.done == 3 && s.current == nil)
}

@Test func todoWriteIsAPlanToo() {
    let s = StepHook.apply(pre("TodoWrite", ["todos": [["content": "A", "status": "completed"],
                                                      ["content": "B", "status": "in_progress"]]]), to: Steps())
    #expect(s.done == 1 && s.current == "B")
}

@Test func actionsKeepOnlyFileNamesNeverContentOrCommands() {
    let edit = StepHook.apply(pre("Edit", ["file_path": "/Users/me/secret/Board.swift", "new_string": "password=1"]), to: Steps())
    #expect(edit.action == "Editing Board.swift")
    let bash = StepHook.apply(pre("Bash", ["command": "curl -H token:abc", "description": "Build the app"]), to: Steps())
    #expect(bash.action == "Build the app")
    let bare = StepHook.apply(pre("Bash", ["command": "rm -rf x"]), to: Steps())
    #expect(bare.action == "Running a command")
    #expect(StepHook.apply(pre("mcp__x__y", ["q": "private"]), to: Steps()).action == "Using a connector")
    // A plan call keeps the last action.
    #expect(StepHook.apply(pre("TodoWrite", ["todos": []]), to: edit).action == "Editing Board.swift")
}

@Test func stopClearsTheActionButKeepsThePlan() {
    let s = StepHook.apply(pre("mcp__ccd_turn__update_plan", three), to: Steps(action: "Reading x"))
    let stopped = StepHook.apply(["session_id": "s1", "hook_event_name": "Stop"], to: s)
    #expect(stopped.action == nil && stopped.plan.count == 3)
}

@Test func unsafeSessionIdsAreRefused() {
    #expect(StepHook.fileName("abc-123_x") == "abc-123_x.json")
    #expect(StepHook.fileName("../../etc/passwd") == nil)
    #expect(StepHook.fileName("") == nil)
    #expect(StepHook.fileName(nil) == nil)
}

@Test func hookWritesReadsAndCleansUp() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let data = { (e: [String: Any]) in try! JSONSerialization.data(withJSONObject: e) }
    StepStore.handle(data(pre("Read", ["file_path": "/a/b.txt"], id: "abc")), in: dir)
    #expect(StepStore.read("abc", in: dir)?.action == "Reading b.txt")
    StepStore.handle(Data("not json".utf8), in: dir)   // ignored, no crash
    StepStore.handle(data(["session_id": "abc", "hook_event_name": "SessionEnd"]), in: dir)
    #expect(StepStore.read("abc", in: dir) == nil)
}

@Test func settingsAddAndRemoveOnlyOurHook() {
    let path = "/Apps/Agent Board.app/Contents/MacOS/agentboard-hook"
    let other: [String: Any] = ["matcher": "Bash", "hooks": [["type": "command", "command": "guard.sh"]]]
    let start: [String: Any] = ["model": "opus", "hooks": ["PreToolUse": [other]]]
    #expect(HookSettings.state(start, hookPath: path, hookExists: true) == .off)

    let on = HookSettings.adding(start, hookPath: path)
    #expect(HookSettings.state(on, hookPath: path, hookExists: true) == .on)
    #expect(HookSettings.state(on, hookPath: path, hookExists: false) == .broken)
    #expect(HookSettings.state(on, hookPath: "/moved/agentboard-hook", hookExists: true) == .broken)
    #expect(HookSettings.commands(in: (on["hooks"] as! [String: Any])["PreToolUse"]).contains("guard.sh"))
    // Adding twice doesn't double up.
    let twice = HookSettings.adding(on, hookPath: path)
    #expect(HookSettings.commands(in: (twice["hooks"] as! [String: Any])["Stop"]).count == 1)

    let off = HookSettings.removing(on)
    #expect(NSDictionary(dictionary: off).isEqual(to: start))
    #expect(HookSettings.removing(["model": "x"])["model"] as? String == "x")
}

@Test func hookCommandQuotesThePath() {
    #expect(HookSettings.command(hookPath: "/A B/it's") == "'/A B/it'\\''s' >/dev/null 2>&1 || true")
}

@Test func questionCardsMarkTheSessionAsWaiting() {
    let ask = pre("AskUserQuestion", ["questions": [["question": "Which colour?", "options": []]]])
    var s = StepHook.apply(ask, to: Steps(action: "Reading x"))
    #expect(s.question == "Which colour?" && s.action == "Reading x")
    s = StepHook.apply(["session_id": "s1", "hook_event_name": "PostToolUse", "tool_name": "AskUserQuestion"], to: s)
    #expect(s.question == nil)
    s = StepHook.apply(pre("ExitPlanMode", [:]), to: s)
    #expect(s.question == "Approve the plan?")
    #expect(StepHook.apply(["session_id": "s1", "hook_event_name": "Stop"], to: s).question == nil)
}

@Test func waitingSessionsCountAsWorkingAndComeFirst() {
    let idle = { (n: String) in Session(pid: 1, sessionId: n, name: n, cwd: "/p/Shop", busy: false, hostSessionId: nil) }
    let g = group([idle("a"), idle("b"), Session(pid: 1, sessionId: "c", name: "c", cwd: "/p/Shop", busy: true, hostSessionId: nil)],
                  waiting: ["b"])
    #expect(g[0].working.map(\.name) == ["b", "c"] && g[0].idle.map(\.name) == ["a"])
}

@Test func answeredQuestionsAreWatchedOnlyForAskingTools() {
    let s = HookSettings.adding([:], hookPath: "/A/agentboard-hook")
    let post = ((s["hooks"] as! [String: Any])["PostToolUse"] as! [[String: Any]])[0]
    #expect(post["matcher"] as? String == "AskUserQuestion|ExitPlanMode")
}

@Test func aTurnEndingOnAQuestionWaitsForAReply() {
    let stop = { (m: String) in StepHook.apply(["session_id": "s1", "hook_event_name": "Stop", "last_assistant_message": m], to: Steps()) }
    #expect(stop("Done. Tests pass.\n\nShall I merge pull request 4?\n").reply == "Shall I merge pull request 4?")
    #expect(stop("Is it OK?\n\nMerged.").reply == nil)          // only the last line counts
    #expect(stop("**Want me to push it?**").reply == "Want me to push it?")
    #expect(StepHook.apply(["session_id": "s1", "hook_event_name": "Stop"], to: Steps()).reply == nil)
    // The next tool call means the reply came: it clears.
    #expect(StepHook.apply(pre("Read", ["file_path": "/a"]), to: stop("Go?")).reply == nil)
}
