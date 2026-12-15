import AppKit
import SwiftUI
import TskCore

/// "Where this comes from": the project, how old the question is, who asked and whether the answer can reach them.
struct ContextBlock: View {
    @ObservedObject var model: ViewerModel
    let task: TskTask

    private var context: NoteContext { NoteContext.read(task.notes) }

    var body: some View {
        let c = context
        VStack(alignment: .leading, spacing: Theme.space(5)) {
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
        .padding(.horizontal, Theme.space(12)).padding(.vertical, Theme.space(9))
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
            HStack(alignment: .firstTextBaseline, spacing: Theme.space(10)) {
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
        VStack(alignment: .leading, spacing: Theme.space(24)) {
            ForEach(questions) { q in
                VStack(alignment: .leading, spacing: Theme.space(4)) {
                    if let header = q.header {
                        Text(header.lowercased() + (q.multiple ? L(" · pick any", pl: " · wybierz dowolne") : ""))
                            .font(Theme.mono(11.5)).foregroundStyle(Theme.faint)
                    }
                    Text(inline(q.text))
                        .font(Theme.mono(questions.count == 1 ? 15 : 13, .semibold))
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(.bottom, Theme.space(8))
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
            HStack(alignment: .firstTextBaseline, spacing: Theme.space(10)) {
                Text(multiple ? (chosen ? "[x]" : "[ ]") : (chosen ? "(•)" : "( )"))
                    .font(Theme.mono(13, .bold))
                    .foregroundStyle(chosen ? Theme.accent : Theme.faint)
                VStack(alignment: .leading, spacing: Theme.space(3)) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.space(8)) {
                        Text(option.label).font(Theme.mono(13, .medium))
                            .foregroundStyle(chosen ? Theme.text : Theme.dim)
                        if option.recommended {
                            Text(L("recommended", pl: "rekomendacja")).font(Theme.mono(11))
                                .foregroundStyle(chosen ? Theme.dim : Theme.faint)
                        }
                    }
                    if !option.detail.isEmpty {
                        Text(option.detail).font(Theme.mono(12)).foregroundStyle(chosen ? Theme.dim : Theme.faint)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.space(8)).padding(.vertical, Theme.space(8))
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(chosen ? Theme.selection : hovered ? Theme.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.12), value: hovered)
    }
}

/// A `review` task leads with what the user must do, then what was done, then the files to open.
struct HandOverView: View {
    let handOver: HandOver
    /// The task's repository, for relative paths.
    let project: String?
    /// Marks check n (from 1): open → passed → failed → open. Nil while saving or for notes-only hand-overs.
    var onCheck: ((Int, String) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space(16)) {
            if let waiting = handOver.waiting {
                VStack(alignment: .leading, spacing: Theme.space(4)) {
                    Text(L("waiting for you", pl: "czeka na ciebie")).font(Theme.mono(11)).foregroundStyle(Theme.faint)
                    Text(inline(waiting))
                        .font(Theme.mono(15, .semibold))
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            if let done = handOver.done {
                VStack(alignment: .leading, spacing: Theme.space(4)) {
                    Text(L("done", pl: "zrobione")).font(Theme.mono(11)).foregroundStyle(Theme.faint)
                    Text(inline(done))
                        .font(Theme.mono(13))
                        .foregroundStyle(Theme.dim)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            if !handOver.checks.isEmpty {
                VStack(alignment: .leading, spacing: Theme.space(4)) {
                    Text(L("check", pl: "sprawdź")).font(Theme.mono(11)).foregroundStyle(Theme.faint)
                    ForEach(Array(handOver.checks.enumerated()), id: \.offset) { index, check in
                        Button {
                            onCheck?(index + 1, Self.nextState(check.state))
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: Theme.space(8)) {
                                Text(Self.mark(check.state))
                                    .foregroundStyle(check.state == "passed" ? Theme.accent : check.state == "failed" ? Theme.danger : Theme.dim)
                                Text(inline(check.text))
                                    .foregroundStyle(check.state == "open" ? Theme.text : Theme.dim)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(Theme.mono(13))
                            .frame(minHeight: 24)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(onCheck == nil)
                        .help(L("Click: passed, again: failed, again: open", pl: "Klik: zaliczone, drugi: niezaliczone, trzeci: otwarte"))
                    }
                }
            }
            if let next = handOver.next {
                VStack(alignment: .leading, spacing: Theme.space(4)) {
                    Text(L("next", pl: "dalej")).font(Theme.mono(11)).foregroundStyle(Theme.faint)
                    Text(inline(next))
                        .font(Theme.mono(13))
                        .foregroundStyle(Theme.dim)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            let existing = handOver.paths.filter { FileManager.default.fileExists(atPath: expand($0)) }
            if !existing.isEmpty {
                VStack(alignment: .leading, spacing: Theme.space(4)) {
                    Text(L("open", pl: "otwórz")).font(Theme.mono(11)).foregroundStyle(Theme.faint)
                    ForEach(existing, id: \.self) { path in
                        Button {
                            NSWorkspace.shared.open(URL(fileURLWithPath: expand(path)))
                        } label: {
                            Text(URL(fileURLWithPath: path).lastPathComponent)
                                .frame(minHeight: 24)
                        }
                        .buttonStyle(LinkTextStyle())
                        .help(path)
                    }
                }
            }
        }
    }

    static func mark(_ state: String) -> String {
        switch state { case "passed": "[✓]"; case "failed": "[✗]"; default: "[ ]" }
    }

    static func nextState(_ state: String) -> String {
        switch state { case "open": "passed"; case "passed": "failed"; default: "open" }
    }

    private func expand(_ path: String) -> String {
        let full = (path as NSString).expandingTildeInPath
        guard !full.hasPrefix("/"), let project else { return full }
        return URL(fileURLWithPath: project).appendingPathComponent(full).path
    }

    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
