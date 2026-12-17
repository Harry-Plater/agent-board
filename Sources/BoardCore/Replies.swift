import Foundation

/// Carries the person's answer from the panel to a session that ended its turn on a question.
/// The end-of-turn hook waits in the background; when a reply appears it wakes the session with it.
public enum Replies {
    public static var folder: URL { StepStore.folder.deletingLastPathComponent().appendingPathComponent("replies") }
    static func file(_ replyId: String, _ f: URL) -> URL { f.appendingPathComponent(replyId + ".reply") }

    // MARK: The panel's side

    /// Records what the person clicked or typed, for that one question only.
    public static func send(_ text: String, to replyId: String, in f: URL = folder) throws {
        guard UUID(uuidString: replyId) != nil else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        try text.write(to: file(replyId, f), atomically: true, encoding: .utf8)
    }

    /// Takes back a reply nobody collected. True if it was still there.
    public static func takeBack(_ replyId: String, in f: URL = folder) -> Bool {
        (try? FileManager.default.removeItem(at: file(replyId, f))) != nil
    }

    // MARK: The hook's side

    /// Waits for the reply to this question. Nil once the question is no longer open: it was answered
    /// in the session, the session ended, or Claude stopped.
    public static func wait(_ replyId: String, session: String, steps: URL = StepStore.folder, in f: URL = folder,
                            every: TimeInterval = 0.5, claudeIsRunning: () -> Bool) -> String? {
        while claudeIsRunning(), StepStore.read(session, in: steps)?.replyId == replyId {
            if let text = try? String(contentsOf: file(replyId, f), encoding: .utf8) {
                // Only whoever removes the file may deliver it, so a reply is never sent twice or after being taken back.
                return takeBack(replyId, in: f) ? text : nil
            }
            Thread.sleep(forTimeInterval: every)
        }
        return nil
    }

    /// What Claude reads when it wakes.
    public static func message(_ reply: String) -> String {
        "The user answered your last question from Agent Board, their own panel on this Mac. Their reply, exactly as they clicked or typed it: \(reply)"
    }

    // MARK: Buttons

    private static let openings = ["do you want me to ", "would you like me to ", "want me to ", "shall i ", "should i ", "can i ", "may i ", "ok to ", "okay to ", "ready for me to ", "ready to "]
    private static let yesNo = ["do ", "does ", "did ", "would ", "want ", "shall ", "should ", "can ", "could ", "may ", "is ", "are ", "was ", "will ", "have ", "has ", "ok ", "okay ", "ready ", "happy "]
    private static let verbs: Set = ["merge", "build", "commit", "push", "open", "send", "start", "ship", "fix", "install", "deploy", "delete", "remove", "create", "add", "update", "run", "publish"]

    /// The two buttons for a yes-or-no question, as (no, yes); nil when a yes wouldn't make sense,
    /// such as "this or that?". The button's words are exactly what is sent.
    public static func buttons(for question: String) -> (no: String, yes: String)? {
        // The question itself is the last sentence: "All done. Shall I merge it?"
        var q = question.lowercased()
        if let end = q.range(of: #"[.!:]\s+(?=[^.!:]*$)"#, options: .regularExpression) { q = String(q[end.upperBound...]) }
        guard !q.contains(" or "), yesNo.contains(where: q.hasPrefix) else { return nil }
        guard let opening = openings.first(where: q.hasPrefix) else {
            // Asking how something went, not offering to do it: "Did it work?" gets "No", never "Not yet".
            let outcome = ["work", "pass", "succeed", "fix"].contains { q.contains($0) }
            return outcome ? ("No, something failed", "Yes, it worked") : ("No", "Yes")
        }
        let verb = q.dropFirst(opening.count).split(separator: " ").first.map(String.init)
        return ("Not yet", verb.map(verbs.contains) == true ? "Yes, \(verb!) it" : "Yes")
    }
}
