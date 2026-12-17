import BoardCore
import Foundation

// Claude Code runs this on each tool call, at the end of each turn, when a session ends and
// before it asks for approval. It never fails: anything unexpected falls back to Claude's own behaviour.
let data = FileHandle.standardInput.readDataToEndOfFile()
let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
if (event["hook_event_name"] as? String) == "PermissionRequest" {
    if let out = Approvals.ask(event), let json = try? JSONSerialization.data(withJSONObject: out) {
        FileHandle.standardOutput.write(json)
    }
} else {
    let waits = CommandLine.arguments.contains(HookSettings.waitForReply)
    // Exit code 2 wakes the session and shows it what was written to the error output.
    if let id = StepStore.handle(data, canReply: waits), let session = event["session_id"] as? String,
       let reply = Replies.wait(id, session: session, claudeIsRunning: { getppid() != 1 }) {
        FileHandle.standardError.write(Data(Replies.message(reply).utf8))
        exit(2)
    }
}
