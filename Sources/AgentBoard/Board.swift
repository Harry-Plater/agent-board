#if canImport(AppKit)
import AppKit
import BoardCore
import Observation
import ServiceManagement
@preconcurrency import UserNotifications

/// Sizes, in points. Matches the prototype.
enum Size {
    static let panelW = 300.0, panelH = 520.0
    static let margin = 78.0          // room around the panel for tabs and shadow
    static let tab = 20.0, tabLong = 44.0, overlap = 10.0
    static let edgeGap = 10.0         // gap from the screen edge when open
}

enum Side { case left, right }

/// Everything that moves. Positions are global, top-left origin, in points.
@MainActor @Observable
final class Board {
    var groups: [ProjectGroup] = []
    var steps: [String: Steps] = [:]
    var hook = HookSettings.State.on
    var hookError: String?
    var requests: [ApprovalRequest] = []
    var prs: [String: SessionPR] = [:]
    var prError: String?
    @ObservationIgnored private var lastPRCheck = Date.distantPast
    @ObservationIgnored private var checkingPRs = false
    @ObservationIgnored private var sessions: [Session] = []
    var phoneError: String?
    @ObservationIgnored private var lastFeed: PhoneFeed.Feed?
    @ObservationIgnored private var lastUpload = Date.distantPast
    @ObservationIgnored private var announced: Set<String> = []
    var campOpen = false
    var someoneWaiting = false
    /// Scenes only move while they can be seen: the panel is out, and not covered (a locked screen counts).
    @ObservationIgnored var onShow = true { didSet { showScenes() } }
    @ObservationIgnored var covered = false { didSet { showScenes() } }
    /// Replies on their way: which question each was for, and when it was sent.
    private var sent: [String: (id: String, at: Date)] = [:]
    /// Question cards answered here, by session, until the session's own file catches up (a second or so).
    @ObservationIgnored private var answeredCards: [String: String] = [:]
    var replyError: String?
    @ObservationIgnored private var worlds: [String: String] = [:]

    // Tabs: how far each sticks out (0…1), which edge it is placed for, and the end tab's x.
    var sideOut = Spring(1)
    var sideAt = Side.right

    @ObservationIgnored var x: Spring
    @ObservationIgnored var y: Spring
    @ObservationIgnored var openX: Double
    @ObservationIgnored var openY: Double
    var tucked = false
    @ObservationIgnored var hEdge = Side.right
    @ObservationIgnored var dragging = false
    @ObservationIgnored var onMove: (Double, Double) -> Void = { _, _ in }
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var last = CACurrentMediaTime()
    @ObservationIgnored private var dragOffset = CGPoint.zero
    @ObservationIgnored private var trail: [(CGPoint, Double)] = []

    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init() {
        let s = Board.topLeftRect(NSScreen.main?.visibleFrame ?? .zero)
        let d = UserDefaults.standard
        openX = d.object(forKey: "openX") as? Double ?? Double(s.maxX) - Size.panelW - Size.edgeGap
        openY = d.object(forKey: "openY") as? Double ?? Double(s.minY) + Size.edgeGap
        // Keep a saved spot on screen, below the menu bar, even if the screens changed.
        openX = min(max(openX, s.minX + Size.edgeGap), s.maxX - Size.panelW - Size.edgeGap)
        openY = min(max(openY, s.minY + Size.edgeGap), s.maxY - Size.panelH - Size.edgeGap)
        x = Spring(openX); y = Spring(openY)
        hEdge = edgeH(); sideAt = hEdge
    }

    // MARK: Screens, in global top-left coordinates

    static var primaryTop: Double { Double(NSScreen.screens.first?.frame.maxY ?? 0) }
    static func topLeftRect(_ r: NSRect) -> CGRect {
        CGRect(x: r.minX, y: primaryTop - r.maxY, width: r.width, height: r.height)
    }
    /// The screen the panel's middle is on.
    var screen: NSScreen {
        let mid = NSPoint(x: x.x + Size.panelW / 2, y: Board.primaryTop - (y.x + Size.panelH / 2))
        return NSScreen.screens.first { $0.frame.contains(mid) } ?? NSScreen.main ?? NSScreen.screens[0]
    }
    var full: CGRect { Board.topLeftRect(screen.frame) }
    var visible: CGRect { Board.topLeftRect(screen.visibleFrame) }

    func edgeH() -> Side { x.x + Size.panelW / 2 > full.midX ? .right : .left }

    // MARK: Moving

    /// Sends the panel to where it should be: its open spot, or tucked away.
    func settle(give: Bool) {
        var tx = openX
        if tucked { tx = hEdge == .right ? full.maxX : full.minX - Size.panelW }
        x.aim(tx, give: give); y.aim(openY, give: give)
        x.tune(give: give); y.tune(give: give)
        run()
    }

    func toggle() {
        tucked.toggle()
        onShow = !tucked
        settle(give: !tucked)   // give when opening, never when closing
        save()
    }

    func run() {
        guard timer == nil else { return }
        last = CACurrentMediaTime()
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.frame() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func frame() {
        let now = CACurrentMediaTime(), dt = min(0.032, now - last)
        last = now
        let rm = reduceMotion
        if !dragging { x.step(dt, reduceMotion: rm); y.step(dt, reduceMotion: rm) }
        if !tucked { hEdge = edgeH() }

        // A tab tucks in, swaps sides while hidden, then comes back out.
        if sideAt != hEdge && sideOut.x < 0.03 { sideAt = hEdge }
        sideOut.aim(sideAt == hEdge ? 1 : 0, give: sideAt == hEdge); sideOut.step(dt, reduceMotion: rm)

        onMove(x.x, y.x)
        if !dragging && [x, y, sideOut].allSatisfy(\.settled) {
            timer?.invalidate(); timer = nil
        }
    }

    // MARK: Dragging and throwing

    func dragBegan(at p: CGPoint) {
        dragging = true
        dragOffset = CGPoint(x: p.x - x.x, y: p.y - y.x)
        trail = []
        run()
    }

    func dragMoved(to p: CGPoint) {
        if tucked { tucked = false; onShow = true }
        let v = visible
        x.x = soften(p.x - dragOffset.x, v.minX, v.maxX - Size.panelW, dimension: v.width)
        y.x = soften(p.y - dragOffset.y, v.minY, v.maxY - Size.panelH, dimension: v.height)
        let t = CACurrentMediaTime()
        trail.append((CGPoint(x: x.x, y: y.x), t))
        trail.removeAll { t - $0.1 > 0.1 }
    }

    func dragEnded() {
        dragging = false
        var vx = 0.0, vy = 0.0
        if let a = trail.first, let b = trail.last, trail.count > 1 {
            let s = max(0.016, b.1 - a.1)
            vx = (b.0.x - a.0.x) / s; vy = (b.0.y - a.0.y) / s
        }
        let v = visible, g = Size.edgeGap
        openX = min(max(x.x + project(velocity: vx), v.minX + g), v.maxX - Size.panelW - g)
        openY = min(max(y.x + project(velocity: vy), v.minY + g), v.maxY - Size.panelH - g)
        x.v = vx; y.v = vy   // hand the throw's speed to the spring
        settle(give: true)
        save()
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(openX, forKey: "openX"); d.set(openY, forKey: "openY")
    }

    // MARK: Sessions

    func reload() {
        let folder = Board.home.appendingPathComponent(".claude/sessions")
        let sessions = SessionReader.read(folder: folder)
        self.sessions = sessions
        var st: [String: Steps] = [:]
        for s in sessions { st[s.sessionId] = StepStore.read(s.sessionId) }
        answeredCards = answeredCards.filter { st[$0.key]?.question == $0.value }
        for (id, _) in answeredCards { st[id]?.question = nil }
        if st != steps { steps = st }
        Approvals.touchHeartbeat()
        let r = Approvals.pending()
        if r != requests { requests = r }
        // A reply is only awaited while the session sits idle; once you answer, it's busy again.
        checkSent(sessions)
        let replying = sessions.filter { !$0.busy && st[$0.sessionId]?.reply != nil }.map(\.sessionId)
        let waiting = Set(st.filter { $0.value.question != nil }.keys).union(r.map(\.sessionId)).union(replying)
            .union(prs.keys)   // a session with an open pull request isn't done yet
        let g = group(sessions, waiting: waiting)
        if g != groups { groups = g }
        syncScenes()
        for s in sessions { if let q = st[s.sessionId]?.question { askAbout(s, q) } }
        if Date().timeIntervalSince(lastPRCheck) > 30 { checkPRs() }
        shareWithPhone()
        for q in r where q.questions == nil && !announced.contains(q.id) { announce(q, sessions: sessions) }
        // Forget answered ones, so the same question asked again notifies again.
        let live = Set(r.map(\.id)).union(sessions.compactMap { s in st[s.sessionId]?.question.map { s.sessionId + "|" + $0 } })
        announced = announced.filter { live.contains($0) || $0.hasPrefix("fail|") || $0.hasPrefix("ready|") }
        if let s = try? readSettings() {
            let h = HookSettings.state(s, hookPath: Board.hookPath.path,
                                       hookExists: FileManager.default.isExecutableFile(atPath: Board.hookPath.path))
            if h != hook { hook = h }
        }
    }

    /// Puts each session's explorer where the session is up to. Idle ones go to camp.
    private func syncScenes() {
        let working = groups.flatMap(\.working), idle = groups.flatMap(\.idle)
        worlds = Worlds.assign((working + idle).map(\.sessionId), keeping: worlds)
        let gear = { (s: Session) in self.worlds[s.sessionId] ?? Worlds.all[0] }
        SceneEngine.shared.sync(working.map { s in
            ["id": s.sessionId, "gear": gear(s), "done": steps[s.sessionId]?.done ?? 0, "total": steps[s.sessionId]?.plan.count ?? 0,
             "state": needsYou(s) ? "ask" : s.busy ? "work" : "still"]
        }, idle: idle.map { ["id": $0.sessionId, "gear": gear($0)] })
        let first = working.first(where: needsYou)
        SceneEngine.shared.lookout(first.map(gear), tabOnRight: sideAt == .right)
        if (first != nil) != someoneWaiting { someoneWaiting = first != nil; showScenes() }
    }

    private func showScenes() {
        SceneEngine.shared.showing = covered ? .nothing : onShow ? .everything : someoneWaiting ? .lookout : .nothing
    }

    /// Waiting for an approval, a question card or a reply.
    func needsYou(_ s: Session) -> Bool { isAsking(s) || awaitingReply(s) }

    /// Its turn ended on a question that hasn't been answered, here or in the session.
    func awaitingReply(_ s: Session) -> Bool {
        guard !s.busy, let st = steps[s.sessionId], st.reply != nil else { return false }
        return st.replyId == nil || sent[s.sessionId]?.id != st.replyId
    }

    /// Which bubbles are open, so one opening or closing is animated.
    var bubbles: [String] {
        requests.map(\.id) + groups.flatMap(\.working).compactMap { s in
            steps[s.sessionId]?.question ?? (awaitingReply(s) ? s.sessionId : nil)
        }
    }

    // MARK: iPhone widget

    /// The secret gist the iPhone widget reads. Sharing stops if this is removed.
    var gistId: String? { UserDefaults.standard.string(forKey: "gistId") }
    var sharing: Bool {
        get { gistId != nil && !UserDefaults.standard.bool(forKey: "phoneOff") }
        set { UserDefaults.standard.set(!newValue, forKey: "phoneOff"); phoneError = nil }
    }

    /// Uploads the status file when it changes (checked each minute), and at least every 5 minutes
    /// so the widget can tell fresh from stale. Off the main thread, through gh.
    private func shareWithPhone() {
        guard sharing, let id = gistId, let gh = PullRequestWatch.gh else { return }
        let since = Date().timeIntervalSince(lastUpload)
        guard since > 60 else { return }
        let inputs = sessions.map { s in
            PhoneFeed.Input(session: s, steps: steps[s.sessionId],
                            approval: requests.contains { $0.sessionId == s.sessionId },
                            pr: prs[s.sessionId].map { ($0.pr.number, $0.pr.checks, $0.pr.url) })
        }
        let feed = PhoneFeed.build(inputs, now: Date())
        if let last = lastFeed, last.items == feed.items, last.idle == feed.idle, since < 300 { return }
        guard let body = try? PhoneFeed.gistPatch(feed) else { return }
        lastUpload = Date()
        Task.detached {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("agentboard-feed.json")
            let ok = (try? body.write(to: file, options: .atomic)) != nil
                && PullRequestWatch.run(gh, ["api", "-X", "PATCH", "gists/\(id)", "--input", file.path]) != nil
            try? FileManager.default.removeItem(at: file)
            await MainActor.run {
                self.phoneError = ok ? nil : "Couldn't update the iPhone widget. Is gh signed in?"
                if ok { self.lastFeed = feed }
            }
        }
    }

    // MARK: Open at login

    var openAtLogin: Bool { SMAppService.mainApp.status == .enabled }
    var loginNeedsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            hookError = nil
        } catch {
            hookError = on ? "Couldn't turn on open at login." : "Couldn't turn off open at login."
        }
    }

    // MARK: Pull requests

    /// Asks GitHub about each session's pull request, at most every 30 seconds, off the main thread.
    private func checkPRs() {
        guard !checkingPRs else { return }
        checkingPRs = true
        lastPRCheck = Date()
        let list = sessions.map { (id: $0.sessionId, cwd: $0.cwd) }, known = prs
        Task.detached {
            let result = PullRequestWatch.check(list, known: known)
            await MainActor.run {
                self.checkingPRs = false
                self.prError = result.error
                self.notifyChanges(old: known, result)
                if result.prs != self.prs { self.prs = result.prs }
            }
        }
    }

    /// Notifies only when something needs the person: checks that failed (not Vercel's daily limit),
    /// a pull request ready while its session waits for a yes, and a merge.
    private func notifyChanges(old: [String: SessionPR], _ r: PullRequestWatch.Result) {
        let name = { (id: String) in self.sessions.first { $0.sessionId == id }?.name ?? "A session" }
        for (id, sp) in r.prs {
            let n = sp.pr.number
            switch sp.pr.checks {
            case let .failed(names):
                let key = "fail|\(sp.repo)#\(n)|\(names)"
                if old[id]?.pr.checks != sp.pr.checks && !announced.contains(key) {
                    announced.insert(key)
                    notify(id: key, title: "Checks failed on PR #\(n)", body: "\(name(id)): \(names.joined(separator: ", "))")
                }
            case .passed:
                let key = "ready|\(sp.repo)#\(n)"
                let waitingForYes = steps[id]?.reply != nil && sessions.first { $0.sessionId == id }?.busy == false
                if waitingForYes && !announced.contains(key) {
                    announced.insert(key)
                    notify(id: key, title: "PR #\(n) is ready to merge", body: "\(name(id)) is waiting for your yes")
                }
            default: break
            }
        }
        for (id, n) in r.merged {
            notify(id: "merged|\(id)|\(n)", title: "PR #\(n) merged", body: name(id))
        }
    }

    // MARK: Approvals

    func name(of sessionId: String) -> String {
        groups.flatMap { $0.working + $0.idle }.first { $0.sessionId == sessionId }?.name ?? "A session"
    }

    func isAsking(_ s: Session) -> Bool {
        steps[s.sessionId]?.question != nil || requests.contains { $0.sessionId == s.sessionId }
    }

    /// One notification per question.
    private func askAbout(_ s: Session, _ q: String) {
        let key = s.sessionId + "|" + q
        guard !announced.contains(key) else { return }
        announced.insert(key)
        notify(id: key, title: "\(s.name) is asking you", body: q)
    }

    /// Only ever called from the person's own click on the panel.
    func answer(_ r: ApprovalRequest, _ a: ApprovalAnswer) {
        do {
            try Approvals.answer(r.id, a)
            SceneEngine.shared.answered(r.sessionId, a == .deny ? "deny" : "allow")
            requests.removeAll { $0.id == r.id }
            hookError = nil
        } catch {
            hookError = "Couldn't send your answer. Answer it in the session instead."
        }
    }

    /// Answers a question card, or hands it back to the session with nil. Only from the person's own click or typing.
    func answer(_ r: ApprovalRequest, _ answers: [String: String]?) {
        do {
            try Approvals.answer(r.id, answers)
            if answers != nil {
                SceneEngine.shared.answered(r.sessionId, "allow")
                // Without this the card's question would open again as a second bubble until the file catches up.
                if let q = steps[r.sessionId]?.question { answeredCards[r.sessionId] = q; steps[r.sessionId]?.question = nil }
            }
            requests.removeAll { $0.id == r.id }
            replyError = nil
        } catch {
            replyError = "Couldn't send your answer. Answer it in the session instead."
        }
    }

    /// Sends the person's click or typing to a session whose turn ended on a question.
    func reply(_ text: String, to s: Session, _ replyId: String) {
        do {
            try Replies.send(text, to: replyId)
            SceneEngine.shared.answered(s.sessionId, text == "Not yet" ? "deny" : "allow")
            sent[s.sessionId] = (replyId, Date())
            replyError = nil
        } catch {
            replyError = "Couldn't send your reply. Answer in the session instead."
        }
    }

    /// Makes sure each reply arrived: the waiting hook collects it at once, and the session starts working.
    /// If not, the question comes back with a message.
    private func checkSent(_ sessions: [Session]) {
        for (session, r) in sent {
            let waited = Date().timeIntervalSince(r.at)
            let s = sessions.first { $0.sessionId == session }
            if s == nil || s?.busy == true || steps[session]?.replyId != r.id {
                if !Replies.takeBack(r.id) { sent[session] = nil; continue }
            } else if waited < 4 || (waited < 20 && !Replies.takeBack(r.id)) { continue }
            _ = Replies.takeBack(r.id)   // never deliver it after saying it failed
            sent[session] = nil
            replyError = "Your reply to \(s?.name ?? "a session") didn't arrive. Answer in the session instead."
        }
    }

    /// A Mac notification; clicking it brings the panel out (see AppDelegate).
    private func announce(_ r: ApprovalRequest, sessions: [Session]) {
        announced.insert(r.id)
        notify(id: r.id, title: "\(sessions.first { $0.sessionId == r.sessionId }?.name ?? "A session") needs approval",
               body: r.detail)
    }

    private func notify(id: String, title: String, body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = String(body.prefix(120))
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }   // no notifications allowed: the card on the panel still shows
            center.add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
        }
    }

    func bringOut() { if tucked { toggle() } }
    func tuckAway() { if !tucked && !dragging { toggle() } }

    // MARK: The steps hook in Claude's settings

    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let settingsURL = home.appendingPathComponent(".claude/settings.json")
    /// The hook program ships beside the app's own program.
    static var hookPath: URL {
        Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("agentboard-hook")
    }

    /// Claude's settings; an empty set if the file doesn't exist yet. Throws if it can't be read.
    private func readSettings() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: Board.settingsURL.path) else { return [:] }
        let data = try Data(contentsOf: Board.settingsURL)
        guard let s = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return s
    }

    /// Adds or removes the hook, keeping the rest of the settings. A copy of the original file
    /// is kept beside it the first time. Says so on the panel if anything goes wrong.
    func setHook(on: Bool) {
        do {
            let s = try readSettings()
            let fm = FileManager.default, backup = Board.settingsURL.appendingPathExtension("agentboard-backup")
            if fm.fileExists(atPath: Board.settingsURL.path), !fm.fileExists(atPath: backup.path) {
                try fm.copyItem(at: Board.settingsURL, to: backup)
            }
            let new = on ? HookSettings.adding(s, hookPath: Board.hookPath.path) : HookSettings.removing(s)
            try fm.createDirectory(at: Board.settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: new, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                .write(to: Board.settingsURL, options: .atomic)
            hookError = nil
        } catch {
            hookError = "Couldn't change Claude's settings. Nothing was changed."
        }
        reload()
    }
}
#endif
