#if canImport(AppKit)
import AppKit
import JavaScriptCore
import Observation
import SwiftUI

/// Runs Resources/scenes.js, which moves and draws every world and the camp.
@MainActor @Observable
final class SceneEngine {
    static let shared = SceneEngine()
    private(set) var failed = false
    enum Showing { case everything, lookout, nothing }
    /// What anyone can see. Only that moves and draws.
    @ObservationIgnored var showing = Showing.everything { didSet { if showing != oldValue { run() } } }
    @ObservationIgnored private let views = NSHashTable<SceneView.Picture>.weakObjects()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var context: JSContext?
    @ObservationIgnored private var scenes: JSValue?
    @ObservationIgnored private var odd = false
    @ObservationIgnored private var last = Date.distantPast

    private init() {
        guard let url = Bundle.main.url(forResource: "scenes", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8), let c = JSContext() else { failed = true; return }
        c.exceptionHandler = { [weak self] _, e in NSLog("Agent Board scenes: %@", e?.toString() ?? "unknown error"); MainActor.assumeIsolated { self?.failed = true } }
        let width: @convention(block) (String, Double) -> Double = { text, size in
            Double((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold)]).width)
        }
        c.setObject(width, forKeyedSubscript: "textWidth" as NSString)
        c.evaluateScript(source)
        context = c
        scenes = c.objectForKeyedSubscript("Scenes")
        run()
    }

    /// One clock for every scene, 24 times a second while they can be seen.
    private func run() {
        timer?.invalidate(); timer = nil
        guard showing != .nothing, !failed else { return }
        last = Date()
        let t = Timer(timeInterval: 1.0 / 24, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.frame() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func frame() {
        let now = Date(), dt = now.timeIntervalSince(last)
        last = now
        guard !still else { return }
        scenes?.invokeMethod("tick", withArguments: [min(dt, 0.05)])
        redraw()
    }

    func add(_ view: SceneView.Picture) { views.add(view) }
    /// Skips rows scrolled out of sight, and draws the slow camp every second time.
    private func redraw() {
        odd.toggle()
        for v in views.allObjects where !v.visibleRect.isEmpty && (v.id != nil || odd || still) {
            if showing == .everything || v.id == SceneView.lookout { v.needsDisplay = true }
        }
    }

    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Tells the scenes what each session is doing. With reduced motion they jump straight to the result.
    func sync(_ sessions: [[String: Any]], idle: [[String: Any]]) {
        guard !failed else { return }
        scenes?.invokeMethod("sync", withArguments: [sessions, idle])
        guard still else { return }
        for _ in 0..<60 { scenes?.invokeMethod("tick", withArguments: [0.05]) }
        redraw()
    }

    /// The world of the session waiting for you, for the figure beside the tab; nil when none is.
    func lookout(_ world: String?, tabOnRight: Bool) { scenes?.invokeMethod("lookout", withArguments: [world ?? NSNull(), tabOnRight]) }
    func mood(_ id: String, _ mood: String?) { scenes?.invokeMethod("mood", withArguments: [id, mood ?? NSNull()]) }
    func answered(_ id: String, _ answer: String) { scenes?.invokeMethod("answer", withArguments: [id, answer]) }
    func x(_ id: String) -> Double { scenes?.invokeMethod("x", withArguments: [id])?.toDouble() ?? 150 }

    /// Draws one session's world, or the camp with no id.
    func draw(_ id: String?, in g: CGContext) {
        guard !failed, let scenes, let context else { return }
        let count = Int(scenes.invokeMethod("draw", withArguments: [id ?? NSNull()])?.toInt32() ?? 0)
        guard count > 0, let ink = scenes.objectForKeyedSubscript("ink")?.jsValueRef,
              let bytes = JSObjectGetTypedArrayBytesPtr(context.jsGlobalContextRef, ink, nil) else { return }
        let texts = scenes.invokeMethod("texts", withArguments: [])?.toArray() as? [String] ?? []
        Ink(numbers: UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: Float.self), count: count), texts: texts).draw(in: g)
    }
}

/// Replays what the pen in scenes.js wrote down. The numbers match `OP` there.
private struct Ink {
    let numbers: UnsafeBufferPointer<Float>
    let texts: [String]

    func draw(in g: CGContext) {
        var i = 0
        func next() -> CGFloat { defer { i += 1 }; return i < numbers.count ? CGFloat(numbers[i]) : 0 }
        func point() -> CGPoint { let x = next(); return CGPoint(x: x, y: next()) }
        func colour() -> CGColor { let r = next(), g = next(), b = next(); return CGColor(srgbRed: r, green: g, blue: b, alpha: next()) }
        // Core Graphics forgets the path once it's used; the scenes expect to use it again.
        func keepingPath(_ use: () -> Void) { let p = g.path; use(); if let p { g.addPath(p) } }
        func blend(_ paint: (CGGradient) -> Void) {
            let colours = [colour(), colour()] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colours, locations: [0, 1]) else { return }
            keepingPath { g.saveGState(); g.clip(); paint(gradient); g.restoreGState() }
        }
        g.setLineJoin(.round)
        while i < numbers.count {
            switch Int(next()) {
            case 1: g.beginPath()
            case 2: g.move(to: point())
            case 3: let p = point(); if g.isPathEmpty { g.move(to: p) } else { g.addLine(to: p) }
            case 4: let c = point(); g.addQuadCurve(to: point(), control: c)
            case 5: let a = point(), b = point(); g.addCurve(to: point(), control1: a, control2: b)
            case 6: let c = point(), r = next(), a = next(); g.addArc(center: c, radius: r, startAngle: a, endAngle: next(), clockwise: false)
            case 7:
                let c = point(), rx = next(), ry = next(), turn = next(), a = next(), b = next(), p = CGMutablePath()
                let t = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: turn).scaledBy(x: rx, y: ry)
                p.addArc(center: .zero, radius: 1, startAngle: a, endAngle: b, clockwise: false, transform: t)
                g.addPath(p)
            case 8:
                let o = point(), w = next(), h = next(), r = min(next(), w / 2, h / 2)
                g.addPath(CGPath(roundedRect: CGRect(x: o.x, y: o.y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil))
            case 9: g.closePath()
            case 10: g.setFillColor(colour()); keepingPath { g.fillPath() }
            case 11:
                g.setStrokeColor(colour()); g.setLineWidth(next()); g.setLineCap(next() == 1 ? .round : .butt)
                keepingPath { g.strokePath() }
            case 12: let a = point(), b = point(); blend { g.drawLinearGradient($0, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
            case 13: let c = point(), r0 = next(), r1 = next(); blend { g.drawRadialGradient($0, startCenter: c, startRadius: r0, endCenter: c, endRadius: r1, options: []) }
            case 14: g.clip()
            case 15: g.saveGState()
            case 16: g.restoreGState()
            case 17: let p = point(); g.translateBy(x: p.x, y: p.y)
            case 18: g.rotate(by: next())
            case 19: let p = point(); g.scaleBy(x: p.x, y: p.y)
            case 20: let n = Int(next()), p = point(), size = next(); write(texts.indices.contains(n) ? texts[n] : "", at: p, size: size, colour: colour(), in: g)
            case 21: let o = point(), w = next(); g.addRect(CGRect(x: o.x, y: o.y, width: w, height: next()))
            default: return
            }
        }
    }

    /// Text from the left, centred on the line it's given. Scenes have y going down, text needs it going up.
    private func write(_ s: String, at p: CGPoint, size: CGFloat, colour: CGColor, in g: CGContext) {
        let font = NSFont.systemFont(ofSize: size, weight: .semibold)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
            .font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour]))
        g.beginPath()   // or the last shape would be filled again along with the letters
        g.saveGState()
        g.translateBy(x: p.x, y: p.y + font.capHeight / 2); g.scaleBy(x: 1, y: -1)
        g.textMatrix = .identity; g.textPosition = .zero
        CTLineDraw(line, g)
        g.restoreGState()
    }
}

/// One session's world, or the camp with no id. A plain view that draws itself: redrawing it
/// never makes SwiftUI lay the panel out again, which kept a processor core busy.
struct SceneView: NSViewRepresentable {
    static let lookout = "lookout"   // the figure beside the tab
    let id: String?

    final class Picture: NSView {
        var id: String?
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            guard let g = NSGraphicsContext.current?.cgContext else { return }
            g.clip(to: bounds)
            SceneEngine.shared.draw(id, in: g)
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }   // drags go to the panel
        override func isAccessibilityElement() -> Bool { false }     // the row's words say the same
    }

    func makeNSView(context: Context) -> Picture {
        let v = Picture()
        v.wantsLayer = true
        v.layerContentsRedrawPolicy = .onSetNeedsDisplay
        SceneEngine.shared.add(v)
        return v
    }
    func updateNSView(_ v: Picture, context: Context) { v.id = id; v.needsDisplay = true }
    func sizeThatFits(_ size: ProposedViewSize, nsView: Picture, context: Context) -> CGSize? {
        id == Self.lookout ? CGSize(width: 76, height: 58) : CGSize(width: 300, height: id == nil ? 56 : 58)
    }
}
#endif
