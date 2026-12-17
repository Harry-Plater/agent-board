#if canImport(AppKit)
import AppKit
import BoardCore
import SwiftUI

/// A turn that ended on a question. The words on a button, or typed in the box, are exactly what is sent.
struct ReplyAsk: View {
    let question: String
    let sessionId: String
    let send: (String) -> Void

    var body: some View {
        Text(question).fixedSize(horizontal: false, vertical: true).arrives(0)
        if let b = Replies.buttons(for: question) {
            HStack {
                BubbleButton(b.no) { send(b.no) }.mood("deny", for: sessionId)
                Spacer()
                BubbleButton(b.yes, filled: true) { send(b.yes) }.mood("allow", for: sessionId)
            }
            .padding(.top, 2).arrives(1)
        }
        TypedAnswer(prompt: Replies.buttons(for: question) == nil ? "Type a reply" : "Or type a reply", send: send).arrives(2)
    }
}

/// A question card: its choices, one question at a time, with room for another answer.
struct CardAsk: View {
    let request: ApprovalRequest
    let questions: [ApprovalRequest.Question]
    let board: Board
    let openSession: () -> Void
    @State private var answers: [String: String] = [:]
    @State private var picked: Set<String> = []
    @State private var started = false

    var body: some View {
        let at = min(answers.count, questions.count - 1), q = questions[at]
        HStack {
            Text(questions.count > 1 ? "Question \(at + 1) of \(questions.count)" : "Question")
            Spacer()
            // The clock stops mattering once you've begun: every touch gives you another minute.
            if !started { Countdown(from: request.created) }
        }
        .font(.system(size: 11)).foregroundStyle(Color.sand).arrives(0)
        Text(q.text).fixedSize(horizontal: false, vertical: true).arrives(1)
        ForEach(Array(q.choices.enumerated()), id: \.offset) { i, choice in
            ChoiceButton(title: choice, on: picked.contains(choice)) {
                if q.several { touch(); picked.formSymmetricDifference([choice]) } else { answer(q, choice) }
            }
            .arrives(2 + i)
        }
        if q.several {
            HStack {
                Spacer()
                BubbleButton("Use these", filled: true) { answer(q, q.choices.filter(picked.contains).joined(separator: ", ")) }
                    .disabled(picked.isEmpty).opacity(picked.isEmpty ? 0.5 : 1)
            }
            .arrives(2 + q.choices.count)
        }
        TypedAnswer(prompt: "Something else", touched: touch) { answer(q, $0) }.id(at).arrives(3 + q.choices.count)
        Button("Answer in the session", action: openSession)
            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Color.sand).underline().arrives(4 + q.choices.count)
    }

    private func touch() { started = true; Approvals.touch(request.id) }

    private func answer(_ q: ApprovalRequest.Question, _ text: String) {
        touch()
        answers[q.text] = text
        picked = []
        if answers.count == questions.count { board.answer(request, answers) }
    }
}

struct Countdown: View {
    let from: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            Text("\(max(0, Int(Approvals.wait - t.date.timeIntervalSince(from))))s").monospacedDigit()
                .help("After this, it goes back to the session")
        }
    }
}

struct ChoiceButton: View {
    let title: String
    let on: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if on { Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)) }
            }
            .foregroundStyle(hover ? Color.bubble : Color.cream)
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(hover ? Color.amber : Color.sand.opacity(on ? 0.2 : 0.08), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.bubbleEdge, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .onHover { hover = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A box to type in. Return or Send sends it.
struct TypedAnswer: View {
    let prompt: String
    var touched: () -> Void = {}
    let send: (String) -> Void
    @State private var text = ""

    var body: some View {
        HStack(spacing: 6) {
            TextField(prompt, text: $text, prompt: Text(""))
                .textFieldStyle(.plain)
                .background(alignment: .leading) {   // the system's own hint is too dark on brown
                    if text.isEmpty { Text(prompt).foregroundStyle(Color(hex: 0xC9A673)).lineLimit(1).accessibilityHidden(true) }
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.bubbleEdge, lineWidth: 0.5))
                .onSubmit(submit)
                .onChange(of: text) { touched() }
            BubbleButton("Send", action: submit).disabled(trimmed.isEmpty).opacity(trimmed.isEmpty ? 0.5 : 1)
        }
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func submit() { if !trimmed.isEmpty { send(trimmed) } }
}
#endif
