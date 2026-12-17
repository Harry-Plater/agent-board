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
    StepStore.handle(data)
}
