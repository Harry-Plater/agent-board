#if canImport(AppKit)
import AppKit
import BoardCore
import SwiftUI

extension Color {
    static let bubble = Color(hex: 0x412402), bubbleEdge = Color(hex: 0xBA7517)
    static let cream = Color(hex: 0xFAEEDA), sand = Color(hex: 0xFAC775)
}

/// A speech bubble under a session's world, its tail pointing at the explorer.
/// The bubble opens first, then its contents arrive one after another.
struct Bubble<Content: View>: View {
    let sessionId: String
    @ViewBuilder let content: Content
    @State private var tail = 150.0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
            .font(.system(size: 12)).foregroundStyle(Color.cream)
            .background(BubbleShape(tail: tail).fill(Color.bubble))
            .overlay(BubbleShape(tail: tail).stroke(Color.bubbleEdge, lineWidth: 0.5))
            .padding(.horizontal, 10).padding(.top, 7).padding(.bottom, 4)
            // Closing, SwiftUI draws the bubble whole while the rows below slide up, so it fades out at once.
            .transition(.asymmetric(insertion: fold, removal: fold.combined(with: .opacity.animation(.easeOut(duration: 0.12)))))
            .task {
                // He scrambles to his spot as the bubble opens, so follow him there.
                tail = SceneEngine.shared.x(sessionId) - 10
                try? await Task.sleep(for: .seconds(0.7))
                withAnimation(.spring(response: 0.3 / Motion.speed, dampingFraction: 1)) { tail = SceneEngine.shared.x(sessionId) - 10 }
            }
    }
}

private var fold: AnyTransition { .modifier(active: Folded(amount: 0), identity: Folded(amount: 1)) }

struct BubbleShape: Shape {
    var tail: Double      // the tip, from the bubble's left edge
    var animatableData: Double { get { tail } set { tail = newValue } }

    func path(in r: CGRect) -> Path {
        let c = 9.0, x = min(max(tail, c + 7), r.maxX - c - 7)
        var p = Path()
        p.move(to: CGPoint(x: c, y: 0))
        p.addLine(to: CGPoint(x: x - 6, y: 0)); p.addLine(to: CGPoint(x: x, y: -6)); p.addLine(to: CGPoint(x: x + 6, y: 0))
        for (corner, end) in [(CGPoint(x: r.maxX, y: 0), CGPoint(x: r.maxX, y: c)), (CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.maxX - c, y: r.maxY)),
                              (CGPoint(x: 0, y: r.maxY), CGPoint(x: 0, y: r.maxY - c)), (CGPoint.zero, CGPoint(x: c, y: 0))] {
            p.addArc(tangent1End: corner, tangent2End: end, radius: c)
        }
        p.closeSubpath()
        return p
    }
}

/// Opens downwards from nothing to full height, pushing the rows below along.
private struct Folded: ViewModifier {
    let amount: Double
    func body(content: Content) -> some View { FoldLayout(amount: amount) { content }.clipped() }
}

private struct FoldLayout: Layout {
    var amount: Double
    var animatableData: Double { get { amount } set { amount = newValue } }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let s = subviews.first?.sizeThatFits(proposal) ?? .zero
        return CGSize(width: s.width, height: s.height * max(0, amount))
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: b.origin, proposal: ProposedViewSize(width: b.width, height: nil))
    }
}

extension View {
    /// Comes in after the bubble has opened, 50 ms behind the one before.
    func arrives(_ place: Int) -> some View { modifier(Arrives(place: place)) }
}

private struct Arrives: ViewModifier {
    let place: Int
    @State private var here = false
    func body(content: Content) -> some View {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        content.opacity(here ? 1 : 0).offset(y: here || reduce ? 0 : 6)
            .onAppear {
                withAnimation(.spring(response: 0.3 / Motion.speed, dampingFraction: 1).delay(reduce ? 0 : 0.3 + 0.05 * Double(place))) { here = true }
            }
    }
}

/// One approval request. Approve is the only filled button; the person's click is the only way to answer.
struct ApprovalAsk: View {
    let request: ApprovalRequest
    let more: Int
    let answer: (ApprovalAnswer) -> Void
    @State private var showAll = false

    var body: some View {
        HStack {
            Text(request.tool.hasPrefix("mcp__") ? "Connector: " + request.tool : request.tool).lineLimit(1)
            Spacer()
            Countdown(from: request.created)
        }
        .font(.system(size: 11)).foregroundStyle(Color.sand).arrives(0)
        VStack(alignment: .leading, spacing: 4) {
            if showAll { ScrollView { detail }.frame(height: 150) } else { detail.lineLimit(3) }
            if request.detail.count > 110 || request.detail.contains("\n") {
                Button(showAll ? "Show less" : "Show all") { showAll.toggle() }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Color.sand).underline()
            }
        }
        .arrives(1)
        HStack(spacing: 6) {
            BubbleButton("Deny") { answer(.deny) }.mood("deny", for: request.sessionId)
            if request.canAlways { BubbleButton("Always allow") { answer(.always) }.mood("allow", for: request.sessionId) }
            Spacer(minLength: 0)
            BubbleButton("Approve", filled: true) { answer(.allow) }.mood("allow", for: request.sessionId)
        }
        .padding(.top, 2).arrives(2)
        if more > 0 { Text("\(more) more waiting").font(.system(size: 11)).foregroundStyle(Color.sand).arrives(3) }
    }

    private var detail: some View {
        Text(request.detail).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BubbleButton: View {
    let title: String
    let filled: Bool
    let action: () -> Void
    init(_ title: String, filled: Bool = false, action: @escaping () -> Void) { self.title = title; self.filled = filled; self.action = action }

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
                .foregroundStyle(filled ? Color.bubble : Color.cream)
                .padding(.horizontal, 11).padding(.vertical, 5)
                .background(filled ? Color.amber : .clear, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(filled ? Color.amber : .bubbleEdge, lineWidth: 0.5))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

extension View {
    /// The explorer's face follows the pointer: hopeful over yes, crestfallen over no.
    func mood(_ m: String, for sessionId: String) -> some View {
        onHover { SceneEngine.shared.mood(sessionId, $0 ? m : nil) }
    }
}
#endif
