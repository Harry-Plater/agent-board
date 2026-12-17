#if canImport(AppKit)
import AppKit
import BoardCore
import Observation

/// Sizes, in points. Matches the prototype.
enum Size {
    static let panelW = 260.0, panelH = 380.0
    static let margin = 34.0          // room around the panel for tabs and shadow
    static let tab = 20.0, tabLong = 44.0, overlap = 10.0
    static let edgeGap = 10.0         // gap from the screen edge when open
}

enum Side { case left, right, top, bottom }
enum Tucked { case side, end }        // tucked into the side edge, or the top/bottom edge

/// Everything that moves. Positions are global, top-left origin, in points.
@MainActor @Observable
final class Board {
    var groups: [ProjectGroup] = []
    var showIdle: Set<String> = []

    // Tabs: how far each sticks out (0…1), which edge it is placed for, and the end tab's x.
    var sideOut = Spring(1)
    var endOut = Spring(1)
    var endX = Spring(14)
    var sideAt = Side.right
    var endAt = Side.top

    @ObservationIgnored var x: Spring
    @ObservationIgnored var y: Spring
    @ObservationIgnored var openX: Double
    @ObservationIgnored var openY: Double
    @ObservationIgnored var tucked: Tucked?
    @ObservationIgnored var hEdge = Side.right
    @ObservationIgnored var vEdge = Side.top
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
        x = Spring(openX); y = Spring(openY)
        hEdge = edgeH(); vEdge = edgeV(); sideAt = hEdge; endAt = vEdge
        endX = Spring(endLeft(hEdge))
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
    func edgeV() -> Side { y.x + Size.panelH / 2 > full.midY ? .bottom : .top }
    func endLeft(_ h: Side) -> Double { h == .right ? 14 : Size.panelW - Size.tabLong - 14 }

    // MARK: Moving

    /// Sends the panel to where it should be: its open spot, or tucked away.
    func settle(give: Bool) {
        var tx = openX, ty = openY
        if tucked == .side { tx = hEdge == .right ? full.maxX : full.minX - Size.panelW }
        if tucked == .end { ty = vEdge == .top ? full.minY - Size.panelH : full.maxY }
        x.aim(tx, give: give); y.aim(ty, give: give)
        x.tune(give: give); y.tune(give: give)
        run()
    }

    func toggle(_ t: Tucked) {
        tucked = tucked == t ? nil : t
        settle(give: tucked == nil)   // give when opening, never when closing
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
        if tucked == nil { hEdge = edgeH(); vEdge = edgeV() }

        // A tab tucks in, swaps sides while hidden, then comes back out.
        if sideAt != hEdge && sideOut.x < 0.03 { sideAt = hEdge }
        sideOut.aim(sideAt == hEdge ? 1 : 0, give: sideAt == hEdge); sideOut.step(dt, reduceMotion: rm)
        if endAt != vEdge && endOut.x < 0.03 { endAt = vEdge }
        endOut.aim(endAt == vEdge ? 1 : 0, give: endAt == vEdge); endOut.step(dt, reduceMotion: rm)
        endX.aim(endLeft(hEdge), give: true); endX.step(dt, reduceMotion: rm)

        onMove(x.x, y.x)
        if !dragging && [x, y, sideOut, endOut, endX].allSatisfy(\.settled) {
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
        tucked = nil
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
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions")
        let g = group(SessionReader.read(folder: folder))
        if g != groups { groups = g }
    }
}
#endif
