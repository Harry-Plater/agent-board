#if canImport(AppKit)
import AppKit
import BoardCore
import ServiceManagement
import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    static let panel = Color(hex: 0x2C2C2A), ink = Color(hex: 0xF1EFE8), soft = Color(hex: 0xB4B2A9)
    static let muted = Color(hex: 0x888780), line = Color(hex: 0x5F5E5A), rule = Color(hex: 0x444441)
    static let mint = Color(hex: 0x9FE1CB), good = Color(hex: 0x5DCAA5), link = Color(hex: 0x85B7EB)
}

/// The whole window: the panel plus its two tabs, drawn as one shape.
struct BoardView: View {
    @Bindable var board: Board

    var body: some View {
        ZStack(alignment: .topLeading) {
            sideTab
            PanelBody(board: board)
                .frame(width: Size.panelW, height: Size.panelH)
                .background(Color.panel, in: RoundedRectangle(cornerRadius: 12))
        }
        .compositingGroup()
        .shadow(color: Color(hex: 0x888780), radius: 0.6)       // one hairline round the whole shape
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        .padding(Size.margin)
        .frame(width: Size.panelW + 2 * Size.margin, height: Size.panelH + 2 * Size.margin, alignment: .topLeading)
        .gesture(drag)
        .contextMenu {
            if board.hook != .off { Button("Turn off steps") { board.setHook(on: false) } }
            if board.gistId != nil {
                Toggle("Share with iPhone widget", isOn: Binding(get: { board.sharing }, set: { board.sharing = $0 }))
            }
            if board.loginNeedsApproval {
                Button("Open at login: allow in System Settings") { SMAppService.openSystemSettingsLoginItems() }
            } else {
                Toggle("Open at login", isOn: Binding(get: { board.openAtLogin }, set: { board.setOpenAtLogin($0) }))
            }
            Button("Quit Agent Board") { NSApp.terminate(nil) }
        }
    }

    /// Drags from anywhere. Uses the mouse's screen position because the window itself moves.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { _ in
                let m = NSEvent.mouseLocation, p = CGPoint(x: m.x, y: Board.primaryTop - m.y)
                if !board.dragging { board.dragBegan(at: p) }
                board.dragMoved(to: p)
            }
            .onEnded { _ in board.dragEnded() }
    }

    private var sideTab: some View {
        let o = max(0, board.sideOut.x) * Size.tab, onLeft = board.sideAt == .right
        return Tab(vertical: true, radii: onLeft ? .init(topLeading: 8, bottomLeading: 8) : .init(bottomTrailing: 8, topTrailing: 8),
                   padding: onLeft ? .trailing : .leading, label: board.tucked ? "Bring the board back" : "Slide into the side") { board.toggle() }
            .frame(width: Size.tab + Size.overlap, height: Size.tabLong)
            .overlay(alignment: onLeft ? .topTrailing : .topLeading) { Fillet(onLeft: onLeft, top: true).offset(x: onLeft ? -Size.overlap : Size.overlap, y: -Fillet.r) }
            .overlay(alignment: onLeft ? .bottomTrailing : .bottomLeading) { Fillet(onLeft: onLeft, top: false).offset(x: onLeft ? -Size.overlap : Size.overlap, y: Fillet.r) }
            .offset(x: onLeft ? -o : Size.panelW - Size.tab - Size.overlap + o, y: 40)
    }
}

/// The small inward curve where a tab meets the panel, so the two read as one shape.
struct Fillet: View {
    static let r = 2.0
    let onLeft: Bool, top: Bool

    var body: some View {
        Path { p in
            let r = Fillet.r
            p.addRect(CGRect(x: 0, y: 0, width: r, height: r))
            // The curve's centre sits out on the tab side, away from the panel.
            let c = CGPoint(x: onLeft ? 0 : r, y: top ? 0 : r)
            p.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        }
        .fill(Color.panel, style: FillStyle(eoFill: true))
        .frame(width: Fillet.r, height: Fillet.r)
    }

}

/// A tab with six dots. Same colour as the panel, so the two look like one piece.
struct Tab: View {
    let vertical: Bool
    let radii: RectangleCornerRadii
    let padding: Edge.Set
    let label: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                ForEach(0..<(vertical ? 3 : 2), id: \.self) { _ in
                    GridRow { ForEach(0..<(vertical ? 2 : 3), id: \.self) { _ in Circle().frame(width: 3, height: 3) } }
                }
            }
            .foregroundStyle(hover ? Color.ink : Color.soft)
            .padding(padding, Size.overlap)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.panel, in: UnevenRoundedRectangle(cornerRadii: radii))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(label)
    }
}

struct PanelBody: View {
    @Bindable var board: Board

    var body: some View {
        let working = board.groups.reduce(0) { $0 + $1.working.count }
        let idle = board.groups.reduce(0) { $0 + $1.idle.count }
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(working > 0 ? Color.good : Color.line).frame(width: 8, height: 8)
                Text(working == 0 && idle == 0 ? "No sessions" : "\(working) working · \(idle) idle")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
            }
            .padding(.horizontal, 10).frame(height: 28)
            Rectangle().fill(Color.rule).frame(height: 0.5)
            if let r = board.requests.first {
                ApprovalCard(request: r, name: board.name(of: r.sessionId), more: board.requests.count - 1) {
                    board.answer(r, $0)
                }
                .id(r.id)
                .transition(.move(edge: .top).combined(with: .opacity))
                Rectangle().fill(Color.rule).frame(height: 0.5)
            }
            ForEach(board.questions, id: \.0.sessionId) { s, q in
                QuestionCard(name: s.name, question: q) { NSWorkspace.shared.open(s.openURL) }
                Rectangle().fill(Color.rule).frame(height: 0.5)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(board.groups) { g in project(g) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.never)
            footer
        }
        .foregroundStyle(Color.ink)
        .font(.system(size: 12))
        .animation(reduceMotion ? nil : .spring(response: 0.42 / Motion.speed, dampingFraction: 1), value: board.requests.first?.id)
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    @ViewBuilder private func project(_ g: ProjectGroup) -> some View {
        Label(g.name, systemImage: "folder")
            .font(.system(size: 11)).foregroundStyle(Color.muted)
            .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 2)
        ForEach(g.working) { Row(session: $0, steps: board.steps[$0.sessionId], asking: board.isAsking($0), pr: board.prs[$0.sessionId]) }
        if !g.idle.isEmpty {
            let open = board.showIdle.contains(g.name)
            Button {
                withAnimation(.spring(response: 0.25 / Motion.speed, dampingFraction: 1)) {
                    if open { board.showIdle.remove(g.name) } else { board.showIdle.insert(g.name) }
                }
            } label: {
                Text("\(open ? "▾" : "▸") \(g.idle.count) idle").font(.system(size: 11)).foregroundStyle(Color.soft)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10).padding(.vertical, 4)
            if open { ForEach(g.idle) { Row(session: $0, steps: board.steps[$0.sessionId], asking: board.isAsking($0), pr: board.prs[$0.sessionId]).transition(.opacity) } }
        }
    }

    /// Switching steps on, or back on if the hook stopped working. Hidden while it works.
    @ViewBuilder private var footer: some View {
        if let e = board.prError ?? board.phoneError {
            Rectangle().fill(Color.rule).frame(height: 0.5)
            Text(e).font(.system(size: 11)).foregroundStyle(Color.soft)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).frame(minHeight: 28)
        }
        if board.hook != .on || board.hookError != nil {
            Rectangle().fill(Color.rule).frame(height: 0.5)
            HStack(spacing: 4) {
                if let e = board.hookError {
                    Text(e).foregroundStyle(Color.soft)
                } else {
                    if board.hook == .broken { Text("Steps paused ·").foregroundStyle(Color.muted) }
                    Button(board.hook == .off ? "Turn on steps" : "Turn back on") { board.setHook(on: true) }
                        .buttonStyle(.plain).foregroundStyle(Color.link)
                }
                Spacer()
            }
            .font(.system(size: 11))
            .padding(.horizontal, 10).frame(minHeight: 28)
        }
    }
}

/// One session: its name (opens it), what it's doing, and its little figure on a track.
struct Row: View {
    let session: Session
    let steps: Steps?
    let asking: Bool
    let pr: SessionPR?
    @State private var hover = false
    private var waitingReply: Bool { !asking && !session.busy && steps?.reply != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
                Button { NSWorkspace.shared.open(session.openURL) } label: {
                    Text(session.name).lineLimit(1).truncationMode(.tail)
                        .foregroundStyle(hover ? Color.link : Color.ink)
                        .underline(hover)
                }
                .buttonStyle(.plain)
                .onHover { hover = $0 }
                .help("Open \(session.name) in Claude")
                if session.busy, let step = steps?.current {
                    Text(step).lineLimit(1).truncationMode(.tail)
                }
                if waitingReply, let q = steps?.reply {
                    Text(q).lineLimit(2).truncationMode(.tail)
                }
                HStack {
                    Text(waitingReply ? "Waiting for your reply" : asking ? (steps?.question != nil ? "Waiting for you" : "Needs approval") : session.busy ? steps?.action ?? "Working" : "Idle")
                        .lineLimit(1).truncationMode(.tail)
                    Spacer()
                    if let s = steps, !s.plan.isEmpty { Text("\(s.done) of \(s.plan.count)").monospacedDigit() }
                }
                .font(.system(size: 11)).foregroundStyle(Color.muted)
                if let pr {
                    Button { NSWorkspace.shared.open(pr.pr.url) } label: {
                        Text(pr.pr.checks.line(pr.pr.number)).lineLimit(1).truncationMode(.tail)
                            .foregroundStyle(prColour(pr.pr.checks))
                    }
                    .buttonStyle(.plain).font(.system(size: 11))
                    .help("Open the pull request on GitHub")
                }
                Track(busy: session.busy, asking: asking || waitingReply, seed: session.sessionId.hashValue,
                      done: steps?.done ?? 0, total: steps?.plan.count ?? 0)
                    .padding(.top, 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 5)
    }
}

/// Colour only where it needs attention: red-ish for failed, mint when ready.
func prColour(_ c: Checks) -> Color {
    switch c {
    case .failed: return Color(hex: 0xF09595)
    case .passed: return .mint
    default: return .soft
    }
}

/// A dashed line with a figure. With a task list, the line has a tick per step, fills up to the
/// steps done and the figure stands there. Without one, a busy figure wanders. Idle ones stay still.
struct Track: View {
    let busy: Bool
    let asking: Bool
    let seed: Int
    let done: Int
    let total: Int
    private var planned: Bool { total > 0 }
    private var progress: Double { Double(done) / Double(max(total, 1)) }
    @State private var at = 0.05
    @State private var up = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                let w = geo.size.width, h = geo.size.height
                Path { p in p.move(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: w, y: h)) }
                    .stroke(Color.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                if planned {
                    // Same mapping as the figure's middle, so it stands exactly on the tick.
                    let x = { (f: Double) in 7 + f * (w - 14) }
                    Rectangle().fill(Color.mint).frame(width: x(progress), height: 1).offset(y: -0.5)
                    ForEach(1..<total, id: \.self) { i in
                        Rectangle().fill(i <= done ? Color.mint : Color.line)
                            .frame(width: 1, height: 6).offset(x: x(Double(i) / Double(total)), y: 2)
                    }
                }
                Figure(waving: asking)
                    .foregroundStyle(busy || asking ? Color.mint : Color.line)
                    .overlay(alignment: at > 0.55 ? .topTrailing : .topLeading) {
                        // "Help?" flips to the figure's left past the middle, so it stays inside the panel.
                        if asking {
                            Text("Help?").font(.system(size: 9, weight: .medium)).foregroundStyle(Color.panel)
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(Color.ink, in: Capsule())
                                .fixedSize()
                                .offset(x: at > 0.55 ? -12 : 12, y: -12)
                        }
                    }
                    .offset(x: 2 + at * (geo.size.width - 14), y: up && !asking ? -3 : 0)
            }
        }
        .frame(height: 16)
        .task(id: "\(busy) \(done) \(total)") {
            let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let spring: Animation? = reduce ? nil : .spring(response: 0.6 / Motion.speed, dampingFraction: 1)
            if planned { withAnimation(spring) { at = progress } }
            guard busy else { if !planned { at = 0.05 }; up = false; return }
            if !reduce { withAnimation(.easeOut(duration: 0.45).repeatForever()) { up = true } }
            guard !planned else { return }
            var rng = SystemRandomNumberGenerator()
            at = Double(abs(seed) % 70) / 100 + 0.1
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2.2))
                let next = Double.random(in: 0.1...0.95, using: &rng)
                withAnimation(spring) { at = next }
            }
        }
    }
}

struct Figure: View {
    var waving = false
    @State private var arm = false

    var body: some View {
        VStack(spacing: 1) {
            Circle().frame(width: 6, height: 6)
            Capsule().frame(width: 4, height: 8)
        }
        .frame(width: 10, height: 15)
        .overlay(alignment: .topTrailing) {
            if waving {
                Capsule().frame(width: 1.5, height: 6)
                    .rotationEffect(.degrees(arm ? 40 : -10), anchor: .bottom)
                    .offset(x: 1, y: 4)
            }
        }
        .task(id: waving) {
            guard waving, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { arm = false; return }
            withAnimation(.easeInOut(duration: 0.35).repeatForever()) { arm = true }
        }
    }
}

/// One approval request. Approve is the only filled button; the person's click is the only way to answer.
struct ApprovalCard: View {
    let request: ApprovalRequest
    let name: String
    let more: Int
    let answer: (ApprovalAnswer) -> Void
    @State private var showAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(name) needs approval").font(.system(size: 12, weight: .medium)).lineLimit(1)
                Spacer()
                TimelineView(.periodic(from: .now, by: 1)) { t in
                    let left = max(0, Int(Approvals.wait - t.date.timeIntervalSince(request.created)))
                    Text("\(left)s").monospacedDigit().foregroundStyle(Color.muted)
                        .help("After this, the request goes back to the session's own prompt")
                }
                .font(.system(size: 11))
            }
            Text(request.tool.hasPrefix("mcp__") ? "Connector: " + request.tool : request.tool)
                .font(.system(size: 11)).foregroundStyle(Color.soft)
            Text(request.detail)
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(Color.ink)
                .lineLimit(showAll ? nil : 3).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if request.detail.count > 90 || request.detail.contains("\n") {
                Button(showAll ? "Show less" : "Show all") { showAll.toggle() }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Color.link)
            }
            HStack(spacing: 6) {
                QuietButton("Deny") { answer(.deny) }
                if request.canAlways { QuietButton("Always allow") { answer(.always) } }
                Spacer()
                Button { answer(.allow) } label: {
                    Text("Approve").font(.system(size: 12, weight: .medium)).foregroundStyle(Color(hex: 0x1F1E1D))
                        .padding(.horizontal, 12).padding(.vertical, 4)
                        .background(Color.ink, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(PressStyle())
            }
            .padding(.top, 2)
            if more > 0 { Text("\(more) more waiting").font(.system(size: 11)).foregroundStyle(Color.muted) }
        }
        .padding(10)
        .frame(maxHeight: 220)
    }
}

/// A question Claude is asking in a session. It can only be answered there, so the button opens it.
struct QuestionCard: View {
    let name: String
    let question: String
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(name) is asking you").font(.system(size: 12, weight: .medium)).lineLimit(1)
            Text(question).font(.system(size: 11)).foregroundStyle(Color.soft).lineLimit(3)
            HStack { Spacer(); QuietButton("Open session", action: open) }
        }
        .padding(10)
    }
}

struct QuietButton: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12)).foregroundStyle(Color.ink)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

/// Shrinks a little while pressed.
struct PressStyle: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.scaleEffect(c.isPressed ? 0.97 : 1).animation(.easeOut(duration: 0.1), value: c.isPressed)
    }
}
#endif
