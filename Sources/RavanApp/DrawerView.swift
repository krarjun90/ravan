import RavanCore
import SwiftUI

struct DrawerView: View {
    @ObservedObject var model: DrawerModel

    private var theme: Theme { .of(model.look) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if model.notificationsAreOff { permissionRow }
            line
            if model.current.items.isEmpty { emptyState } else { list }
            if model.current.needsPager { pager }
        }
        .frame(width: 400)
        .foregroundStyle(theme.text)
        .clipShape(RoundedRectangle(cornerRadius: DrawerShape.radius, style: .continuous))
        .background(DrawerShape(arrowX: model.arrowX).fill(theme.ground))
    }

    private var line: some View { theme.line.frame(height: 1) }

    private var header: some View {
        HStack(spacing: 12) {
            if !model.showsHistory, let heads = StatusIcon.image(waiting: model.waiting.count), !model.waiting.isEmpty {
                Image(nsImage: heads).resizable().interpolation(.high).scaledToFit().frame(height: 34).accessibilityHidden(true)
            }
            Text(model.heading).font(.system(size: 16, weight: .bold))
            Spacer()
            if model.showsHistory { Button("Back") { model.show(history: false) }.buttonStyle(SmallButtonStyle(theme: theme)) }
        }
        .padding(.horizontal, 18)
        .frame(height: 60)
    }

    private var permissionRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            line
            HStack {
                Text("Notifications are off, so new questions only change the count.")
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Turn on") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!) }
                    .buttonStyle(SmallButtonStyle(theme: theme))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            HeadsImage(name: "heads-0").frame(width: 176, height: 176)
            Text(model.showsHistory ? "No answers yet" : "No agent is waiting for you").font(.system(size: 13)).foregroundStyle(theme.soft)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    private var list: some View {
        ViewThatFits(in: .vertical) {
            rows
            ScrollView { rows }
        }
        .frame(maxHeight: 560)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.current.items) { question in
                if question.id != model.current.items.first?.id { line }
                QuestionRow(model: model, question: question, theme: theme)
            }
        }
    }

    private var pager: some View {
        VStack(spacing: 0) {
            line
            HStack {
                Button("Newer") { model.go(to: model.current.index - 1) }.disabled(!model.current.hasNewer)
                Spacer()
                Text(model.current.label).font(.system(size: 13)).monospacedDigit().foregroundStyle(theme.soft)
                Spacer()
                Button("Older") { model.go(to: model.current.index + 1) }.disabled(!model.current.hasOlder)
            }
            .buttonStyle(SmallButtonStyle(theme: theme))
            .padding(.horizontal, 18)
            .frame(height: 50)
        }
    }
}

private struct QuestionRow: View {
    @ObservedObject var model: DrawerModel
    let question: Question
    let theme: Theme
    @State private var isReplying = false

    private var isWaiting: Bool { question.status == .waiting }
    private var isExpanded: Bool { model.expanded == question.id }
    private var prompt: String { question.choices.isEmpty ? "Type your answer" : "Or type your own answer" }
    private var hasDraft: Bool { !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if isWaiting {
                Button { model.expand(isExpanded ? nil : question.id) } label: { summary }.buttonStyle(.plain)
            } else {
                summary
            }
            if isExpanded { answers }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, isExpanded ? 16 : 12)
        .background(isExpanded ? theme.openRow : .clear)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: isExpanded ? 6 : 3) {
            HStack {
                Text(verbatim: question.source)
                Spacer()
                TimelineView(.periodic(from: .now, by: 30)) { _ in Text(age) }
            }
            .font(.system(size: 12))
            .foregroundStyle(theme.soft)
            Text(verbatim: question.text)
                .font(.system(size: isExpanded ? 17 : 14, weight: isExpanded ? .semibold : isWaiting ? .medium : .regular))
                .foregroundStyle(theme.text)
                .lineSpacing(2)
                .lineLimit(isExpanded ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
            if !isWaiting {
                Text(verbatim: question.outcome)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else if let deadline = question.deadline, let answer = question.defaultAnswer {
                (Text(verbatim: "Uses \"\(answer)\" in ") + Text(deadline, style: .relative)).font(.system(size: 13)).foregroundStyle(theme.soft)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var answers: some View {
        VStack(spacing: 8) {
            ForEach(Array(question.choices.enumerated()), id: \.offset) { index, choice in
                let isSuggested = index == 0 && question.choices.count > 1
                Button { model.answer(question, choice) } label: {
                    HStack {
                        Text(verbatim: choice).font(.system(size: 14, weight: isSuggested ? .semibold : .regular)).multilineTextAlignment(.leading)
                        Spacer()
                        if isSuggested { Text("Suggested").font(.system(size: 12)).opacity(0.75) }
                    }
                }
                .buttonStyle(ChoiceButtonStyle(theme: theme, isSuggested: isSuggested))
            }
            replyField
        }
        .onAppear { isReplying = question.choices.isEmpty }
    }

    private var replyField: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ReplyField(text: $model.draft, isFocused: $isReplying, color: theme.text, label: prompt, send: send)
                .background(alignment: .topLeading) {
                    if model.draft.isEmpty { Text(prompt).font(.system(size: 14)).foregroundStyle(theme.soft).accessibilityHidden(true) }
                }
                .padding(.vertical, 11)
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(hasDraft ? Theme.ink : theme.soft)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(hasDraft ? AnyShapeStyle(Theme.goldFill) : AnyShapeStyle(theme.fill)))
            }
            .buttonStyle(.plain)
            .disabled(!hasDraft)
            .accessibilityLabel("Send")
            .padding(.vertical, 7)
        }
        .padding(.leading, 14)
        .padding(.trailing, 7)
        .background(RoundedRectangle(cornerRadius: 10).fill(theme.field).strokeBorder(isReplying ? Color(red: 0.85, green: 0.63, blue: 0.25) : theme.edge))
        .contentShape(Rectangle())
        .onTapGesture { isReplying = true }
    }

    private var age: String {
        let date = question.closedAt ?? question.createdAt
        guard -date.timeIntervalSinceNow >= 60 else { return "now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: .now)
    }

    private func send() { model.answer(question, model.draft) }
}
