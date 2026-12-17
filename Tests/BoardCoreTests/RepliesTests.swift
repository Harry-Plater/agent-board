import Foundation
import Testing
@testable import BoardCore

private func tempDir() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
private func event(_ kind: String, _ more: [String: Any] = [:]) -> Data {
    try! JSONSerialization.data(withJSONObject: ["session_id": "s1", "hook_event_name": kind].merging(more) { $1 })
}
private let asks = event("Stop", ["last_assistant_message": "All done.\n\nShall I merge it?"])

@Test func aReplyReachesTheSessionThatAsked() throws {
    let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let id = try #require(StepStore.handle(asks, canReply: true, in: dir))
    try Replies.send("Yes, merge it", to: id, in: dir)
    #expect(Replies.wait(id, session: "s1", steps: dir, in: dir) { true } == "Yes, merge it")
    #expect(!Replies.takeBack(id, in: dir))   // collected, so it can't be sent twice
}

@Test func theWaitEndsWhenTheQuestionIsNoLongerOpen() throws {
    let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    // Answered in the session: Claude carries on, or ends another turn.
    for next in [event("PreToolUse", ["tool_name": "Read"]), asks, event("SessionEnd")] {
        let id = try #require(StepStore.handle(asks, canReply: true, in: dir))
        StepStore.handle(next, canReply: true, in: dir)
        try Replies.send("Yes", to: id, in: dir)
        #expect(Replies.wait(id, session: "s1", steps: dir, in: dir) { true } == nil)
        #expect(Replies.takeBack(id, in: dir))   // still there, so the panel can say it wasn't delivered
    }
    let id = try #require(StepStore.handle(asks, canReply: true, in: dir))
    #expect(Replies.wait(id, session: "s1", steps: dir, in: dir) { false } == nil)   // Claude quit
}

@Test func onlyAWaitingHookOffersAReply() {
    let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    #expect(StepStore.handle(asks, in: dir) == nil)
    #expect(StepStore.handle(event("Stop", ["last_assistant_message": "All done."]), canReply: true, in: dir) == nil)
    #expect(StepStore.read("s1", in: dir)?.replyId == nil)
    #expect(throws: (any Error).self) { try Replies.send("x", to: "../../x", in: dir) }
}

@Test func buttonsOnlyForYesOrNoQuestions() {
    #expect(Replies.buttons(for: "Do you want me to merge PR #12 once every check passes?")?.yes == "Yes, merge it")
    #expect(Replies.buttons(for: "The tests pass. Shall I commit these changes?")?.yes == "Yes, commit it")
    #expect(Replies.buttons(for: "Should I look at the second one too?")?.yes == "Yes")
    #expect(Replies.buttons(for: "Is that right?")?.no == "No")
    #expect(Replies.buttons(for: "Did both of those work on your screen?").map { [$0.no, $0.yes] } == ["No, something failed", "Yes, it worked"])
    #expect(Replies.buttons(for: "Want me to start on it?")?.no == "Not yet")
    #expect(Replies.buttons(for: "Should I merge it or wait?") == nil)
    #expect(Replies.buttons(for: "Which colour do you want?") == nil)
}

@Test func theEndOfTurnHookCanWakeTheSession() {
    let s = HookSettings.adding([:], hookPath: "/A b/agentboard-hook")
    let group = ((s["hooks"] as! [String: Any])["Stop"] as! [[String: Any]])[0]
    let handler = (group["hooks"] as! [[String: Any]])[0]
    #expect(handler["asyncRewake"] as? Bool == true && handler["async"] == nil)
    #expect(handler["command"] as? String == "[ -x '/A b/agentboard-hook' ] || exit 0; exec '/A b/agentboard-hook' wait-for-reply")
}
