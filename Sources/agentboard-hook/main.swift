import BoardCore
import Foundation

// Claude Code runs this on each tool call, at the end of each turn and when a session ends.
// It reads the event from stdin and records the session's steps for the panel. It never fails.
StepStore.handle(FileHandle.standardInput.readDataToEndOfFile())
