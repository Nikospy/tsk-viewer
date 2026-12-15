import AppKit
import SwiftUI
import TskCore

/// Prototype A, "Terminal": one monospace face, hierarchy by brightness rather than size.
struct ViewerPanel: View {
    @ObservedObject var model: ViewerModel
    @State private var confirmArchive = false
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: Theme.space(0)) {
            toolbar
            Hairline()
            if let error = model.error { ErrorBanner(text: error) }
            if model.allGroups.isEmpty {
                BoardEmptyState(loading: model.loading && model.lastRefresh == nil, showingAll: model.includeOthers,
                                dispatch: model.dispatch)
            } else {
                HStack(spacing: Theme.space(0)) {
                    sidebar.frame(width: Theme.sidebarWidth)
                    Rectangle().fill(Theme.line).frame(width: 1)
                    detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .font(Theme.mono(13))
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .frame(width: Theme.panelSize.width, height: Theme.panelSize.height)
        .background(Theme.panel)
        .focusEffectDisabled()
        .environment(\.colorScheme, .dark)
        .id(model.language)
        // Esc clears the search first, then closes the panel.
        .onExitCommand { if model.query.isEmpty { model.closePanel?() } else { model.query = ""; searching = false } }
        .onChange(of: visibleIDs, initial: true) { _, ids in keepSelectionVisible(ids) }
    }

    private var visibleIDs: [String] { model.groups.flatMap { $0.tasks.map(\.id) } }

    /// Opening the panel lands on the first task; a task that leaves the list hands over to the next one.
    private func keepSelectionVisible(_ ids: [String]) {
        guard !model.saving else { return }
        if let id = model.selectedID, ids.contains(id) { return }
        if let first = ids.first { Task { await model.select(first) } } else { model.selectedID = nil }
    }

    private func refresh() async {
        await model.refresh()
        if let id = model.selectedID { await model.select(id, reload: true) }
    }

    private var refreshHelp: String {
        let refresh = L("Refresh (⌘R)", pl: "Odśwież (⌘R)")
        guard let date = model.lastRefresh else { return refresh }
        return refresh + L(" · last read ", pl: " · ostatni odczyt ") + date.formatted(date: .omitted, time: .shortened)
    }

    private var toolbar: some View {
        HStack(spacing: Theme.space(10)) {
            Text("tsk").font(Theme.mono(13, .bold)).foregroundStyle(Theme.accent)
            Text("~").foregroundStyle(Theme.faint)
            Text(L("waiting for me", pl: "czeka na mnie")).font(Theme.mono(13, .semibold))
            Text("[\(model.attentionCount)]").foregroundStyle(Theme.faint)
            Spacer()
            HStack(spacing: Theme.space(2)) {
                Button(L("for me", pl: "dla mnie")) { model.includeOthers = false }
                    .buttonStyle(GhostButtonStyle(active: !model.includeOthers))
                Button(L("all", pl: "wszystkie")) { model.includeOthers = true }
                    .buttonStyle(GhostButtonStyle(active: model.includeOthers))
            }
            Button { Task { await refresh() } } label: {
                ZStack {
                    if model.loading { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.clockwise") }
                }
                .frame(width: 14, height: 16)
            }
            .buttonStyle(GhostButtonStyle())
            .keyboardShortcut("r", modifiers: .command)
            .disabled(model.loading || model.saving || model.loadingDetail)
            .help(refreshHelp)
            Menu {
                Button(L("Name agents", pl: "Nazwij agentów")) { model.openAgentNames?() }
                Button(L("Settings", pl: "Ustawienia")) { model.openSettings?() }
                Divider()
                Button(L("Quit TskViewer", pl: "Zakończ TskViewer")) { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .frame(width: 26, height: 26)
            .help(L("More", pl: "Więcej"))
        }
        .padding(.leading, Theme.space(18)).padding(.trailing, Theme.space(12))
        .frame(height: 44)
    }

    private var searchField: some View {
        HStack(spacing: Theme.space(8)) {
            Image(systemName: "magnifyingglass").foregroundStyle(searching ? Theme.accent : Theme.faint)
            TextField(L("search topic or task  ⌘F", pl: "szukaj tematu lub zadania  ⌘F"), text: $model.query)
                .textFieldStyle(.plain)
                .focused($searching)
                .onSubmit { if let first = model.groups.first?.tasks.first { Task { await model.select(first.id) } } }
            if !model.query.isEmpty {
                Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Theme.faint)
                    .help(L("Clear (Esc)", pl: "Wyczyść (Esc)"))
            }
        }
        .font(Theme.mono(13))
        .padding(.horizontal, Theme.space(10)).padding(.vertical, Theme.space(8))
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(searching ? Theme.selection : Theme.hover))
        .padding(.horizontal, Theme.space(8)).padding(.top, Theme.space(10))
        .background(Button("") { searching = true }.keyboardShortcut("f", modifiers: .command).opacity(0))
    }

    private var sidebar: some View {
        VStack(spacing: Theme.space(0)) {
            searchField
            if model.groups.isEmpty {
                Text(L("nothing matches", pl: "nic nie pasuje")).foregroundStyle(Theme.faint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.space(1)) {
                    ForEach(model.groups) { group in
                        GroupHeader(group: group, checked: Set(group.tasks.map(\.id)).isSubset(of: model.checked)) {
                            model.toggleGroup(group)
                        }
                        .padding(.top, group.id == model.groups.first?.id ? 2 : 14).padding(.bottom, Theme.space(6))
                        ForEach(group.tasks) { task in
                            TaskRow(task: task, times: model.times[task.id], health: model.health(task),
                                    selected: model.selectedID == task.id,
                                    checked: model.checked.contains(task.id)) { model.toggleCheck(task.id) }
                                .onTapGesture {
                                    if NSEvent.modifierFlags.contains(.command) {
                                        model.toggleCheck(task.id)
                                    } else {
                                        // Only a deliberate click clears the last send result; automatic hand-over keeps it.
                                        if model.selectedID != task.id { model.dispatch = nil }
                                        Task { await model.select(task.id) }
                                    }
                                }
                        }
                    }
                }
                .padding(.horizontal, Theme.space(8)).padding(.vertical, Theme.space(12))
            }
            .scrollIndicators(.never)
            }
            Hairline()
            Group {
                if model.checked.isEmpty {
                    Text("$ \(model.lastCommand ?? "tsk list --all --json")")
                        .lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                } else {
                    HStack(spacing: Theme.space(8)) {
                        Text("[x] \(model.checked.count)").foregroundStyle(Theme.accent).fixedSize()
                        Text("·")
                        Button(L("clear", pl: "wyczyść")) { model.clearChecks() }.buttonStyle(LinkTextStyle())
                        Spacer(minLength: 0)
                        Button {
                            if confirmArchive { confirmArchive = false; Task { await model.archiveChecked() } }
                            else {
                                confirmArchive = true
                                Task { try? await Task.sleep(for: .seconds(3)); confirmArchive = false }
                            }
                        } label: {
                            Label(confirmArchive ? L("sure? \(model.checked.count)", pl: "na pewno? \(model.checked.count)")
                                                 : L("archive", pl: "archiwizuj"), systemImage: "archivebox")
                        }
                        .buttonStyle(LinkTextStyle())
                        .fixedSize()
                        .foregroundStyle(confirmArchive ? Theme.ask : Theme.accent)
                        .help(L("Archives every checked task: they leave the board, statuses stay, no agent gets a message. Click twice.",
                                pl: "Archiwizuje wszystkie zaznaczone: znikają z tablicy, statusy zostają, żaden agent nie dostaje wiadomości. Kliknij dwa razy."))
                    }
                }
            }
            .font(Theme.mono(11)).foregroundStyle(Theme.faint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.space(18)).padding(.vertical, Theme.space(9))
        }
        .background(Theme.side)
        .disabled(model.saving)
    }

    @ViewBuilder private var detail: some View {
        if let detail = model.detail {
            TaskDetail(model: model, detail: detail)
                .id(detail.task.id)
        } else if model.loadingDetail {
            ProgressView().controlSize(.small)
        } else if let error = model.detailError {
            VStack(spacing: Theme.space(6)) {
                Text(L("cannot read the task", pl: "nie można odczytać zadania")).foregroundStyle(Theme.danger)
                Text(error).font(Theme.mono(11.5)).foregroundStyle(Theme.dim).textSelection(.enabled)
            }
            .padding(Theme.space(24))
        } else {
            Text(L("pick a task", pl: "wybierz zadanie")).foregroundStyle(Theme.faint)
        }
    }
}

// MARK: - List

private struct TaskRow: View {
    let task: TskTask
    let times: TaskTimes?
    let health: [TaskHealth]
    let selected: Bool
    let checked: Bool
    let onCheck: () -> Void
    @State private var hovered = false

    /// Nobody is waiting live: outside Herdr, the agent gone, or it already went on with an assumption.
    private var dormant: Bool { health.contains { if case .stale = $0 { false } else { true } } }
    private var muted: Bool { !checked && (!task.status.needsAttention || dormant) }

    var body: some View {
        HStack(alignment: .top, spacing: Theme.space(10)) {
            // The status glyph turns into a checkbox on hover; ⌘-click on the row does the same.
            Group {
                if checked || hovered {
                    Button(action: onCheck) {
                        Text(checked ? "[x]" : "[ ]")
                            .foregroundStyle(checked ? Theme.accent : Theme.dim)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("Check to send several tasks to the agent (⌘-click)", pl: "Zaznacz, żeby wysłać kilka zadań agentowi (⌘-klik)"))
                } else {
                    Text(task.status.glyph).foregroundStyle(task.status.tint)
                }
            }
            .font(Theme.mono(13, .bold))
            .frame(width: 26, alignment: .leading)
            VStack(alignment: .leading, spacing: Theme.space(3)) {
                Text(task.title)
                    .font(Theme.mono(13, .medium))
                    .foregroundStyle(muted ? Theme.dim : Theme.text)
                    .lineLimit(1).truncationMode(.tail)
                (Text("\(task.id) · ").foregroundColor(selected ? Theme.dim : Theme.faint)
                    + Text(task.status.terminalLabel).foregroundColor(task.status.tint)
                    + Text(times.map { " · " + BoardTimes.label($0.created) } ?? "").foregroundColor(selected ? Theme.dim : Theme.faint))
                    .font(Theme.mono(11.5))
                    .lineLimit(1)
                    .help(times.map { L("added ", pl: "dodane ") + BoardTimes.label($0.created)
                        + L(" · changed ", pl: " · zmienione ") + BoardTimes.label($0.updated) } ?? "")
                // Signals that nobody may be waiting any more: the user can archive these without reading them.
                if !health.isEmpty {
                    Text(health.map(\.label).joined(separator: " · "))
                        .font(Theme.mono(11)).foregroundStyle(selected ? Theme.dim : Theme.faint)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.space(10)).padding(.vertical, Theme.space(9))
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(selected ? Theme.selection : hovered ? Theme.hover : .clear)
        )
        // Muting by colour, not opacity: opacity took the meta line below 3:1.
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.12), value: hovered)
    }
}

/// A topic's header: a click checks all its tasks, so the whole topic can be archived or sent at once.
private struct GroupHeader: View {
    let group: TaskGroup
    let checked: Bool
    let onToggle: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: Theme.space(8)) {
                if checked || hovered {
                    Text(checked ? "[x]" : "[ ]").foregroundStyle(checked ? Theme.accent : Theme.dim)
                }
                Text(group.title).lineLimit(1).truncationMode(.middle)
                DashedRule()
                Text("\(group.tasks.count)")
            }
            .font(Theme.mono(11))
            .foregroundStyle(hovered ? Theme.dim : Theme.faint)
            .padding(.horizontal, Theme.space(10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(L("Check every task in this topic", pl: "Zaznacz wszystkie zadania tego tematu"))
    }
}

private struct DashedRule: View {
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                path.move(to: CGPoint(x: 0, y: proxy.size.height / 2))
                path.addLine(to: CGPoint(x: proxy.size.width, y: proxy.size.height / 2))
            }
            .stroke(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
        .frame(height: 1)
    }
}

// MARK: - Detail

private struct TaskDetail: View {
    @ObservedObject var model: ViewerModel
    let detail: ViewerModel.Detail

    var body: some View {
        VStack(spacing: Theme.space(0)) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.space(0)) {
                    (Text("\(detail.task.id) · \(detail.task.projectName) · ").foregroundColor(Theme.faint)
                        + Text(detail.task.status.rawValue).foregroundColor(detail.task.status.tint))
                        .font(Theme.mono(11.5))
                    if let times = model.times[detail.task.id] {
                        Text(L("added ", pl: "dodane ") + BoardTimes.label(times.created)
                            + L(" · changed ", pl: " · zmienione ") + BoardTimes.label(times.updated))
                            .font(Theme.mono(11.5))
                            .foregroundStyle(Theme.faint)
                            .padding(.top, Theme.space(4))
                    }
                    if !model.titleRepeatsQuestion(detail) {
                    Text(detail.task.title)
                        .font(Theme.mono(17, .bold))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(.top, Theme.space(10))
                    }
                    if detail.task.status.needsAttention {
                        ContextBlock(model: model, task: detail.task).padding(.top, Theme.space(12))
                    }
                    Group {
                        if let parsed = model.parsed(detail) {
                            QuestionsView(model: model, detail: detail, questions: parsed.questions)
                            if !parsed.rest.isEmpty {
                                NotesView(source: parsed.rest).padding(.top, Theme.space(18))
                            }
                        } else if detail.task.status == .review, let handOver = model.handOver(detail) {
                            HandOverView(handOver: handOver, project: detail.task.project,
                                         onCheck: model.saving || handOver.checks.isEmpty ? nil : { n, state in Task { await model.setCheck(n, to: state) } })
                            if !handOver.rest.isEmpty {
                                NotesView(source: handOver.rest).padding(.top, Theme.space(24))
                            }
                        } else if detail.task.notes.isEmpty {
                            Text(L("no notes", pl: "brak notatek")).foregroundStyle(Theme.faint)
                        } else {
                            NotesView(source: detail.task.notes)
                        }
                    }
                    .padding(.top, Theme.space(16))
                    if !detail.task.steps.isEmpty { steps.padding(.top, Theme.space(18)) }
                    if let error = model.detailError {
                        Callout(text: error, color: Theme.danger).padding(.top, Theme.space(18))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.space(28)).padding(.vertical, Theme.space(22))
            }
            .scrollIndicators(.never)
            ActionBar(model: model, detail: detail)
        }
    }

    private var steps: some View {
        let done = detail.task.steps.filter(\.done).count
        return VStack(alignment: .leading, spacing: Theme.space(6)) {
            Text(L("steps", pl: "kroki") + " \(done)/\(detail.task.steps.count)")
                .font(Theme.mono(11.5)).foregroundStyle(Theme.faint)
            ForEach(detail.task.steps) { step in
                HStack(alignment: .firstTextBaseline, spacing: Theme.space(10)) {
                    Text(step.done ? "[x]" : "[ ]").foregroundStyle(step.done ? Theme.ok : Theme.faint)
                    Text(step.title)
                        .strikethrough(step.done, color: Theme.faint)
                        .foregroundStyle(step.done ? Theme.faint : Theme.text)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

// MARK: - Decision bar

/// The bottom bar holds the only decisions on screen: a reply prompt and one primary action.
private struct ActionBar: View {
    @ObservedObject var model: ViewerModel
    let detail: ViewerModel.Detail
    @FocusState private var replyFocused: Bool
    /// The action waiting for its second click ("sure?"), if any.
    @State private var confirming: TaskAction?

    private var available: [TaskAction] { TaskAction.available(for: detail.task.status) }
    /// With recognised options the primary button sends the picks; the field becomes an optional comment.
    private var questions: [AgentQuestion]? { model.parsed(detail)?.questions }
    private var pickedReply: String? {
        questions.flatMap { QuestionParser.reply($0, picks: model.picks(detail, $0), comment: detail.reply) }
    }
    private var quickAction: TaskAction? { available.first { !$0.requiresReply && $0 != .archive } }
    private var replyAction: TaskAction? { available.first { $0.requiresReply } }
    private var hasText: Bool { !detail.reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: Theme.space(0)) {
            Hairline()
            AgentStrip(model: model)
                .padding(.horizontal, Theme.space(16)).padding(.top, Theme.space(10))
            // The outcome of the last action sits by the button that caused it; below the notes nobody saw it.
            if let message = detail.message {
                Text(message)
                    .font(Theme.mono(12))
                    .foregroundStyle(message == L("Saved.", pl: "Zapisano.") ? Theme.ok : Theme.ask)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.space(16)).padding(.top, Theme.space(8))
            }
            Group {
                if detail.requiresInspection {
                    inspection
                } else if detail.retry != nil {
                    retry
                } else if available.isEmpty {
                    Text(L("view only — the agent changes this status", pl: "tylko do podglądu — ten status zmienia agent"))
                        .font(Theme.mono(12)).foregroundStyle(Theme.faint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, Theme.space(6))
                } else if replyAction == nil {
                    plainActions
                } else {
                    composer
                }
            }
            .padding(.horizontal, Theme.space(16)).padding(.top, Theme.space(8)).padding(.bottom, Theme.space(10))
        }
        .background(Theme.side)
        .disabled(model.saving)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: Theme.space(8)) {
            HStack(spacing: Theme.space(10)) {
                HStack(spacing: Theme.space(8)) {
                    Text(Theme.replyMarker).font(Theme.mono(13, .bold)).foregroundStyle(Theme.accent)
                    TextField("", text: Binding(get: { model.detail?.reply ?? "" }, set: { model.setReply($0) }),
                              prompt: Text(questions != nil ? L("comment, optional…", pl: "komentarz, opcjonalnie…")
                                           : replyAction == .sendBack ? L("what to fix…", pl: "uwagi do poprawki…") : L("reply to the agent…", pl: "odpowiedz agentowi…"))
                                .foregroundColor(Theme.faint))
                        .textFieldStyle(.plain)
                        .font(Theme.mono(13))
                        .focused($replyFocused)
                        .onSubmit(send)
                    if questions == nil { Button(action: send) {
                        Image(systemName: "return")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(hasText ? Theme.accent : Theme.faint)
                            .frame(width: 26, height: 22)
                            .background(RoundedRectangle(cornerRadius: 5).fill(hasText ? Theme.selection : .clear))
                    }
                    .buttonStyle(.plain)
                    .disabled(!hasText)
                    .help(replyAction?.title ?? "") }
                }
                .padding(.leading, Theme.space(12)).padding(.trailing, Theme.space(6)).frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.raised))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(replyFocused ? Theme.accent : Theme.line, lineWidth: 1)
                )
                .shadow(color: replyFocused ? Theme.accent.opacity(0.18) : .clear, radius: 4)
                .animation(.easeOut(duration: 0.15), value: replyFocused)
                if questions != nil { answerButton } else if let quickAction { quickButton(quickAction) }
            }
            hintRow
        }
    }

    @ViewBuilder private var answerButton: some View {
        if model.saving {
            ProgressView().controlSize(.small).frame(width: 112, height: 38)
        } else {
            Button(L("send answer", pl: "wyślij odpowiedź")) { answer() }
                .buttonStyle(SolidButtonStyle(fill: Theme.accent, hoverFill: Theme.accentHover, foreground: Theme.accentText))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(pickedReply == nil)
        }
    }

    private func answer() {
        guard let questions, pickedReply != nil else { return }
        Task { await model.answer(questions) }
    }

    /// Statuses with nothing to answer: open can go to the agents' queue, every live task can be archived.
    private var plainActions: some View {
        VStack(alignment: .leading, spacing: Theme.space(8)) {
            HStack(spacing: Theme.space(10)) {
                Text(detail.task.status == .open
                     ? L("inbox — no agent has it yet", pl: "skrzynka — żaden agent go jeszcze nie ma")
                     : L("the agent changes this status; you can archive the task", pl: "ten status zmienia agent; możesz zarchiwizować zadanie"))
                    .font(Theme.mono(12)).foregroundStyle(Theme.faint)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let quickAction { quickButton(quickAction) }
            }
            hintRow
        }
    }

    /// Archive sits apart from the primary action, small and on the right, behind its own "sure?".
    private var hintRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.space(10)) {
            Text(hint).font(Theme.mono(11)).foregroundStyle(Theme.faint)
                .lineLimit(2).truncationMode(.tail).help(hint)
                .frame(maxWidth: .infinity, alignment: .leading)
            if available.contains(.archive) && !model.saving {
                Button { click(.archive) } label: {
                    Label(confirming == .archive ? L("sure?", pl: "na pewno?") : TaskAction.archive.title.lowercased(),
                          systemImage: "archivebox")
                }
                .buttonStyle(GhostButtonStyle(active: confirming == .archive,
                                              accent: confirming == .archive ? Theme.ask : Theme.accent))
                .help(L("Archives the task: it leaves the board, its status stays, no agent gets a message.", pl: "Archiwizuje zadanie: znika z tablicy, status zostaje, żaden agent nie dostaje wiadomości."))
            }
        }
    }

    /// Accept and Archive need a second click within 3 s; the rest act at once.
    private func click(_ action: TaskAction) {
        if action.needsSecondClick && confirming != action {
            confirming = action
            Task {
                try? await Task.sleep(for: .seconds(3))
                if confirming == action { confirming = nil }
            }
        } else {
            confirming = nil
            model.choose(action)
        }
    }

    @ViewBuilder private func quickButton(_ action: TaskAction) -> some View {
        if model.saving {
            ProgressView().controlSize(.small).frame(width: 112, height: 38)
        } else {
            Button { click(action) } label: {
                Text(confirming == action ? L("sure?", pl: "na pewno?") : action.title.lowercased())
            }
            .buttonStyle(quickStyle(action))
            .keyboardShortcut(.return, modifiers: .command)
        }
    }

    private func quickStyle(_ action: TaskAction) -> SolidButtonStyle {
        if confirming == action { return SolidButtonStyle(fill: Theme.ask, hoverFill: Theme.ask, foreground: Theme.panel) }
        if action == .accept { return SolidButtonStyle(fill: Theme.ok, hoverFill: Theme.okHover, foreground: Theme.okText) }
        return SolidButtonStyle(fill: Theme.accent, hoverFill: Theme.accentHover, foreground: Theme.accentText)
    }

    private var hint: String {
        if confirming == .accept {
            return hasText ? L("click again to mark it done — the text goes to the notes as a comment", pl: "kliknij jeszcze raz, żeby oznaczyć jako zrobione — tekst trafi do notatek jako komentarz")
                : L("click again to mark it done", pl: "kliknij jeszcze raz, żeby oznaczyć jako zrobione")
        }
        if confirming == .archive { return L("click again — the task goes to the archive, no agent gets a message", pl: "kliknij jeszcze raz — zadanie trafi do archiwum, agent nie dostanie wiadomości") }
        if questions != nil {
            guard let line = pickedReply else {
                return L("pick an answer to every question", pl: "wybierz odpowiedź na każde pytanie")
            }
            let outside = NoteContext.read(detail.task.notes).outsideHerdr
            let to = model.targetAgent.map { " → " + ($0.name ?? $0.folder) }
                ?? (outside ? L(" → board only, the agent runs outside Herdr", pl: " → tylko tablica, agent działa poza Herdrem") : "")
            return "⌘⏎ \(Language.current.replyPrefix) \(line)\(to)"
        }
        let quick = "⌘⏎ " + (quickAction?.title.lowercased() ?? "")
        if replyAction == nil {
            // Open tasks have no agent yet; ready and started have no primary action at all.
            return quickAction == nil ? L("nothing to decide here", pl: "tu nie ma nic do decyzji")
                : quick + L(" · agents can pick it up; no message is sent", pl: " · agenci mogą go wziąć; nikt nie dostaje wiadomości")
        }
        let prefix = Language.current.replyPrefix
        // With text in the field both keys keep it: ⏎ replies, ⌘⏎ agrees or accepts with it as a comment.
        let both = "⏎ " + (replyAction?.title.lowercased() ?? "") + " · " + quick
        if let agent = model.targetAgent, model.checked.isEmpty {
            let name = agent.name ?? agent.folder
            return hasText ? both + L(" · the text goes to the notes as “\(prefix)” and to \(name)", pl: " · tekst trafi do notatek jako „\(prefix)” i do \(name)")
                : quick + L(" · \(name) gets a message", pl: " · \(name) dostanie wiadomość")
        }
        if hasText { return both + L(" · the text goes to the notes as “\(prefix)”", pl: " · tekst trafi do notatek jako „\(prefix)”") }
        return quick + (quickAction == .accept
            ? L(" · or write what to fix", pl: " · albo napisz, co poprawić")
            : L(" · or reply in your own words", pl: " · albo odpowiedz własnymi słowami"))
    }

    private func send() {
        if questions != nil { answer(); return }
        guard hasText, let replyAction else { return }
        model.choose(replyAction)
        Task { await model.sendReply() }
    }

    private var retry: some View {
        HStack(spacing: Theme.space(12)) {
            Text(L("reply saved, status unchanged", pl: "odpowiedź zapisana, status bez zmian")).font(Theme.mono(12)).foregroundStyle(Theme.ask)
            Spacer()
            Button(L("retry status", pl: "ponów status")) { Task { await model.retryStatus() } }
                .buttonStyle(SolidButtonStyle(fill: Theme.accent, hoverFill: Theme.accentHover, foreground: Theme.accentText))
                .help(L("Retrying does not append the reply a second time.", pl: "Ponowienie nie dopisuje odpowiedzi drugi raz."))
        }
    }

    private var inspection: some View {
        VStack(alignment: .leading, spacing: Theme.space(8)) {
            Text(L("unknown whether the reply was saved — check the notes before sending it again", pl: "nie wiadomo, czy odpowiedź się zapisała — sprawdź notatki, zanim wyślesz ją ponownie"))
                .font(Theme.mono(12)).foregroundStyle(Theme.ask)
            if !detail.reply.isEmpty {
                Text("\(Theme.replyMarker) \(detail.reply)").font(Theme.mono(12)).foregroundStyle(Theme.dim)
                    .textSelection(.enabled).lineLimit(3)
            }
            Button(L("checked — read the fresh state", pl: "sprawdziłem — odczytaj świeży stan")) { Task { await model.acknowledgeInspection() } }
                .buttonStyle(GhostButtonStyle(active: true))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Agent

/// Picks the Herdr agent that hears about decisions and gets tasks to discuss.
private struct AgentStrip: View {
    @ObservedObject var model: ViewerModel

    private var split: (matching: [HerdrAgent], others: [HerdrAgent]) { model.agentSplit }
    private var count: Int { model.dispatchTasks.count }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space(5)) {
            HStack(spacing: Theme.space(8)) {
                Text(L("to agent ›", pl: "do agenta ›")).foregroundStyle(Theme.faint)
                if model.agents.isEmpty {
                    Text(L("no herdr agents", pl: "brak agentów herdr")).foregroundStyle(Theme.faint)
                        .help(model.agentError ?? L("Herdr reports no agents.", pl: "Herdr nie zgłasza żadnego agenta."))
                } else {
                    picker
                }
                Spacer(minLength: 8)
                if model.sendingToAgent {
                    ProgressView().controlSize(.mini).frame(width: 60)
                } else {
                    Button(model.checked.isEmpty ? L("discuss", pl: "omów") : L("discuss checked (\(count))", pl: "omów zaznaczone (\(count))")) {
                        Task { await model.sendForDiscussion() }
                    }
                    .buttonStyle(GhostButtonStyle(active: !model.checked.isEmpty))
                    .disabled(model.targetAgent?.reachable != true || count == 0)
                    .help(L("Sends the tasks to the agent to discuss and carry out; the tsk status does not change.", pl: "Wysyła zadania agentowi do omówienia i realizacji; status w tsk się nie zmienia."))
                }
            }
            .font(Theme.mono(12))
            if let pane = model.senderPane, model.sender?.reachable != true {
                Text(model.sender == nil
                     ? L("the agent that asked (\(pane)) is gone — pick another", pl: "agenta, który pytał (\(pane)), już nie ma — wybierz innego")
                     : L("the agent that asked is not reachable now", pl: "agent, który pytał, jest teraz nieosiągalny"))
                    .font(Theme.mono(11))
                    .foregroundStyle(Theme.faint)
            }
            if let dispatch = model.dispatch {
                Text(dispatch.text)
                    .font(Theme.mono(11))
                    .foregroundStyle(dispatch.ok ? Theme.ok : Theme.danger)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
        }
    }

    private var picker: some View {
        Menu {
            if !split.matching.isEmpty {
                Section(L("in this project", pl: "w tym projekcie")) { ForEach(split.matching) { item($0) } }
            }
            if !split.others.isEmpty {
                Section(L("others", pl: "pozostałe")) { ForEach(split.others) { item($0) } }
            }
            Divider()
            Button(L("Name agents", pl: "Nazwij agentów")) { model.openAgentNames?() }
            Button(L("no agent", pl: "bez agenta")) { model.chooseAgent(nil) }
        } label: {
            HStack(spacing: Theme.space(6)) {
                Text(model.targetAgent.map(model.agentLabel) ?? L("pick…", pl: "wybierz…"))
                    .foregroundStyle(model.targetAgent == nil ? Theme.faint : Theme.text)
                    .lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.faint)
            }
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help(L("The agent gets a message after agree, accept, a reply and the “discuss” button; archive and “to do” send nothing. Defaults to the agent that asked, else the one remembered for the project.", pl: "Agent dostaje wiadomość po zgodzie, akceptacji, odpowiedzi i przycisku „omów”; archiwizuj i „do zrobienia” nic nie wysyłają. Domyślnie ten, który pytał, inaczej zapamiętany dla projektu."))
    }

    private func item(_ agent: HerdrAgent) -> some View {
        Button {
            model.chooseAgent(agent.paneID)
        } label: {
            let text = model.agentLabel(agent) + (agent.supported ? "" : L(" · unsupported", pl: " · nieobsługiwany"))
            if agent.paneID == model.targetPane { Label(text, systemImage: "checkmark") } else { Text(text) }
        }
        .disabled(!agent.reachable)
    }
}

// MARK: - Small pieces

struct LinkTextStyle: ButtonStyle {
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(hovered ? Theme.text : Theme.dim)
            .underline(hovered)
            .onHover { hovered = $0 }
    }
}

private struct Callout: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(Theme.mono(12))
            .foregroundStyle(color)
            .textSelection(.enabled)
            .padding(.horizontal, Theme.space(12)).padding(.vertical, Theme.space(8))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.opacity(0.1)))
    }
}

private struct ErrorBanner: View {
    let text: String
    var body: some View {
        Text("! \(text)")
            .font(Theme.mono(12))
            .foregroundStyle(Theme.danger)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.space(18)).padding(.vertical, Theme.space(8))
            .background(Theme.danger.opacity(0.1))
    }
}

private struct BoardEmptyState: View {
    let loading: Bool
    let showingAll: Bool
    /// Answering the last task empties the board; the send result must still be visible.
    let dispatch: (text: String, ok: Bool)?
    var body: some View {
        VStack(spacing: Theme.space(8)) {
            if loading {
                ProgressView().controlSize(.small)
            } else {
                Text(showingAll ? L("the board is empty", pl: "tablica jest pusta") : L("✓ all done", pl: "✓ wszystko załatwione"))
                    .font(Theme.mono(15, .bold))
                    .foregroundStyle(showingAll ? Theme.dim : Theme.ok)
                Text(showingAll ? L("there are no live tasks", pl: "nie ma żadnych żywych zadań") : L("nothing waits for your reply or acceptance", pl: "nic nie czeka na twoją odpowiedź ani akceptację"))
                    .foregroundStyle(Theme.dim)
                if let dispatch {
                    Text(dispatch.text)
                        .font(Theme.mono(11))
                        .foregroundStyle(dispatch.ok ? Theme.ok : Theme.danger)
                        .textSelection(.enabled)
                        .padding(.top, Theme.space(10))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
