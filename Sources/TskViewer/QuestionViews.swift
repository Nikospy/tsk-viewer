import SwiftUI
import TskCore

/// "Where this comes from": the project, how old the question is, who asked and whether the answer can reach them.
struct ContextBlock: View {
    @ObservedObject var model: ViewerModel
    let task: TskTask

    private var context: NoteContext { NoteContext.read(task.notes) }

    var body: some View {
        let c = context
        VStack(alignment: .leading, spacing: 5) {
            Text(origin(c)).foregroundStyle(Theme.dim)
            agentLine(c)
            if let from = c.from { labelled(L("from", pl: "od"), from) }
            if let goal = c.goal { labelled(L("goal", pl: "cel"), goal) }
            if task.status == .blocked, let assumption = c.assumption {
                labelled(L("meanwhile", pl: "w międzyczasie"), assumption)
                    .lineLimit(2).truncationMode(.tail)
                    .help(assumption)
            }
        }
        .font(Theme.mono(12))
        .lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 2) }
    }

    private func origin(_ c: NoteContext) -> String {
        let project = task.project == nil ? L("on the desk", pl: "na biurku") : L("in \(task.projectName)", pl: "w \(task.projectName)")
        let what = switch task.status {
        case .blocked: c.fromConversation
            ? L("Question from a conversation \(project), unanswered in the terminal", pl: "Pytanie z rozmowy \(project), bez odpowiedzi w terminalu")
            : L("Question \(project)", pl: "Pytanie \(project)")
        case .review: L("Work to review \(project)", pl: "Praca do odbioru \(project)")
        default: L("Task \(project)", pl: "Zadanie \(project)")
        }
        guard let times = model.times[task.id] else { return what + "." }
        return what + ", " + L("asked ", pl: "z ") + BoardTimes.label(times.created) + " (" + Ago.text(times.created) + ")."
    }

    @ViewBuilder private func agentLine(_ c: NoteContext) -> some View {
        if c.outsideHerdr {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(L("Agent outside Herdr: the answer lands only on the board.",
                       pl: "Agent poza Herdrem: odpowiedź trafi tylko na tablicę."))
                    .foregroundStyle(Theme.ask)
                    .lineLimit(1)
                if let command = c.resumeCommand {
                    let full = c.resumeFolder.map { "cd \"\($0)\" && \(command)" } ?? command
                    Button(L("copy resume", pl: "kopiuj resume")) { model.copyToClipboard(full) }
                        .buttonStyle(LinkTextStyle())
                        .fixedSize()
                        .help(full)
                }
            }
        }
        // A signed Herdr agent, alive or gone, is shown by the agent strip below; one place for it.
    }

    private func labelled(_ label: String, _ value: String, color: Color = Theme.faint) -> some View {
        (Text(label + " › ").foregroundColor(Theme.faint) + Text(value).foregroundColor(color == Theme.faint ? Theme.dim : color))
            .textSelection(.enabled)
    }
}

enum Ago {
    static func text(_ date: Date, now: Date = Date()) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 60 { return L("\(max(minutes, 1)) min ago", pl: "\(max(minutes, 1)) min temu") }
        let hours = minutes / 60
        if hours < 24 { return L("\(hours) h ago", pl: "\(hours) h temu") }
        let days = hours / 24
        return L(days == 1 ? "1 day ago" : "\(days) days ago", pl: days == 1 ? "wczoraj" : "\(days) dni temu")
    }
}

/// The agent's options as choices; the recommendation is preselected, so the default answer is one click.
struct QuestionsView: View {
    @ObservedObject var model: ViewerModel
    let detail: ViewerModel.Detail
    let questions: [AgentQuestion]

    var body: some View {
        let picks = model.picks(detail, questions)
        VStack(alignment: .leading, spacing: 18) {
            ForEach(questions) { q in
                VStack(alignment: .leading, spacing: 6) {
                    if let header = q.header {
                        Text(header.lowercased() + (q.multiple ? L(" · pick any", pl: " · wybierz dowolne") : ""))
                            .font(Theme.mono(11.5)).foregroundStyle(Theme.faint)
                    }
                    Text(inline(q.text))
                        .font(Theme.mono(questions.count == 1 ? 15 : 13.5, .semibold))
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(.bottom, 4)
                    ForEach(q.options) { option in
                        OptionRow(option: option, multiple: q.multiple, chosen: picks[q.id]?.contains(option.id) ?? false) {
                            model.pick(option, in: q, questions: questions)
                        }
                    }
                }
            }
        }
        .disabled(model.saving || detail.retry != nil || detail.requiresInspection)
    }

    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

private struct OptionRow: View {
    let option: QuestionOption
    let multiple: Bool
    let chosen: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(multiple ? (chosen ? "[x]" : "[ ]") : (chosen ? "(•)" : "( )"))
                    .font(Theme.mono(13, .bold))
                    .foregroundStyle(chosen ? Theme.accent : Theme.faint)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(option.label).font(Theme.mono(13, .medium))
                            .foregroundStyle(chosen ? Theme.text : Theme.dim)
                        if option.recommended {
                            Text(L("recommended", pl: "rekomendacja")).font(Theme.mono(10.5))
                                .foregroundStyle(Theme.accent.opacity(0.8))
                        }
                    }
                    if !option.detail.isEmpty {
                        Text(option.detail).font(Theme.mono(12)).foregroundStyle(Theme.faint)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(chosen ? Theme.selection : hovered ? Theme.hover : .clear))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(chosen ? Theme.accent.opacity(0.35) : Theme.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.12), value: hovered)
    }
}
