import Foundation

// Talks to the Herdr app through its `hc` CLI (terminals and agents) and `herdr-app` (panes in the window).
// The old Herdr TUI (`herdr agent …`, pane ids like w5Q:p3) is gone; see context/foundation/herdr-agents.md.

public enum AgentStatus: String, Sendable {
    case idle, working, blocked, done, unknown
}

/// (pane, terminal, session) must still match right before a prompt is sent.
public struct AgentIdentity: Equatable, Hashable, Sendable {
    public let paneID: String
    public let terminalID: String
    public let session: String?
}

public struct HerdrAgent: Equatable, Sendable, Identifiable {
    /// The hc address (`t1sz`, or `machine/t1sz` on another machine): what `hc send` and tsk notes use.
    public let paneID: String
    public let terminalID: String
    public let kind: String
    public let status: AgentStatus
    public let cwd: String
    public let foregroundCwd: String?
    public let name: String?
    public let session: String?
    /// The terminal title the agent keeps up to date, e.g. its session topic; tells agents in one folder apart.
    public let title: String?
    /// The Herdr window pane showing this terminal (`p…`), when it sits in a tab; renames go there.
    public let appPane: String?

    public var id: String { paneID }
    public var identity: AgentIdentity { AgentIdentity(paneID: paneID, terminalID: terminalID, session: session) }
    /// The foreground process directory is where the agent really works; the pane cwd is the fallback.
    public var directory: String { foregroundCwd ?? cwd }
    public var folder: String { URL(fileURLWithPath: directory).lastPathComponent }
    /// Any agent that reports its state to Herdr: hc refuses blocked ones itself.
    public var supported: Bool { status != .unknown || ScreenGuard.supportedKinds.contains(kind) }
    /// hc itself refuses blocked agents; unknown status is never trusted.
    public var reachable: Bool { supported && (status == .idle || status == .working || status == .done) }

    public init(paneID: String, terminalID: String, kind: String, status: AgentStatus, cwd: String,
                foregroundCwd: String? = nil, name: String? = nil, session: String? = nil, title: String? = nil,
                appPane: String? = nil) {
        self.paneID = paneID; self.terminalID = terminalID; self.kind = kind; self.status = status
        self.cwd = cwd; self.foregroundCwd = foregroundCwd; self.name = name; self.session = session; self.title = title
        self.appPane = appPane
    }

    /// `claude-code` → `claude`: the screen guard and the UI know agents by their short kind.
    static func kind(_ app: String) -> String {
        app == "claude-code" ? "claude" : app
    }

    /// One row of `hc ls --json`; shells (no status) are not agents.
    init?(hcRow json: Any?, window: [String: HerdrParse.WindowPane] = [:]) {
        guard let row = json as? [String: Any], let address = row["address"] as? String,
              let app = row["agent"] as? String, let cwd = row["cwd"] as? String,
              let status = row["status"] as? String, (row["state"] as? String ?? "live") == "live" else { return nil }
        let pane = window[address]
        self.init(paneID: address, terminalID: address, kind: HerdrAgent.kind(app),
                  status: AgentStatus(rawValue: status) ?? .unknown, cwd: cwd,
                  name: pane?.name, title: (row["where"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                  appPane: pane?.pane)
    }
}

public enum HerdrParse {
    public struct WindowPane: Equatable, Sendable {
        public let pane: String
        public let name: String?
    }

    /// `hc ls --json`: `{"terminals":[{address, agent, cwd, status, where, …}]}`.
    public static func agents(_ stdout: String, window: [String: WindowPane] = [:]) throws -> [HerdrAgent] {
        let root = try JSONSerialization.jsonObject(with: Data(stdout.utf8)) as? [String: Any]
        guard let rows = root?["terminals"] as? [Any] else {
            throw HerdrError.unexpected(L("hc ls: unexpected response shape", pl: "hc ls: nieoczekiwany kształt odpowiedzi"))
        }
        return rows.compactMap { HerdrAgent(hcRow: $0, window: window) }
    }

    /// `hc get <t> --json`: the terminal now, as an agent; nil when it is no agent or no longer live.
    public static func agent(_ stdout: String) -> HerdrAgent? {
        guard let row = try? JSONSerialization.jsonObject(with: Data(stdout.utf8)) as? [String: Any],
              let address = row["address"] as? String, let cwd = row["cwd"] as? String,
              (row["state"] as? String) == "live",
              let status = row["status"] as? [String: Any], let app = status["app"] as? String else { return nil }
        return HerdrAgent(paneID: address, terminalID: address, kind: HerdrAgent.kind(app),
                          status: AgentStatus(rawValue: status["state"] as? String ?? "") ?? .unknown,
                          cwd: cwd, foregroundCwd: (row["foreground"] as? [String: Any])?["cwd"] as? String)
    }

    /// `herdr-app ls`: which window pane shows each terminal, and the name given to that pane.
    public static func window(_ stdout: String) -> [String: WindowPane] {
        guard let root = try? JSONSerialization.jsonObject(with: Data(stdout.utf8)) as? [String: Any],
              let spaces = root["spaces"] as? [[String: Any]] else { return [:] }
        var result: [String: WindowPane] = [:]
        for space in spaces {
            for tab in space["tabs"] as? [[String: Any]] ?? [] {
                for terminal in tab["terminals"] as? [[String: Any]] ?? [] {
                    guard let address = terminal["terminal"] as? String, let pane = terminal["pane"] as? String else { continue }
                    let name = (terminal["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    result[address] = WindowPane(pane: pane, name: name)
                }
            }
        }
        return result
    }

    /// hc prints plain error text; the first line is enough for the user.
    public static func errorLine(_ output: CommandOutput) -> String {
        let text = (output.stderr.isEmpty ? output.stdout : output.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.components(separatedBy: .newlines).first.flatMap { $0.isEmpty ? nil : $0 } ?? L("code", pl: "kod") + " \(output.exitCode)"
    }

    /// An hc address: `t1sz`, or `machine/t1sz`.
    public static func isAddress(_ text: String) -> Bool {
        text.range(of: #"^(?:[A-Za-z0-9][A-Za-z0-9_.-]*/)?t[0-9a-z]+$"#, options: .regularExpression) != nil
    }
}

public enum HerdrError: Error, LocalizedError, Equatable, Sendable {
    case missing(String)
    case unexpected(String)

    public var errorDescription: String? {
        switch self {
        case .missing(let path): L("Herdr app CLI not found: \(path)", pl: "Nie znaleziono narzędzia Herdr: \(path)")
        case .unexpected(let message): message
        }
    }
}

public enum PathMatch {
    /// Compare only resolved paths (/tmp vs /private/tmp).
    public static func inside(_ project: String, _ path: String) -> Bool {
        let root = resolved(project), candidate = resolved(path)
        return candidate == root || candidate.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    static func resolved(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return URL(fileURLWithPath: path).standardizedFileURL.path }
        defer { free(real) }
        return String(cString: real)
    }
}

// MARK: - Screen guard

public enum ScreenVerdict: Equatable, Sendable {
    case ready
    case dialog(String)
    case unrecognized
}

/// herdr 0.9.3 reports some decision dialogs as done/idle, and the Enter from `agent prompt` then picks
/// the default option. A prompt goes out only when the bottom of the screen is the agent's plain input box.
public enum ScreenGuard {
    public static let supportedKinds: Set<String> = ["claude", "codex", "omp", "grok"]

    static let dialogs: [(name: String, pattern: String)] = [
        ("claude_akceptacja_planu", #"Would you like to proceed\?"#),
        ("claude_wyjscie_z_planu", #"Exit plan mode\?"#),
        ("claude_zaufanie_folderu", #"Quick safety check: Is this a project you created"#),
        ("codex_zaufanie_folderu", #"Trust this folder\? Codex"#),
        ("codex_limit", #"Approaching rate limits"#),
    ]

    /// Known decision dialogs only. Agents in the Herdr app report their own state, so `hc` already
    /// refuses blocked ones; this is the second net for a dialog reported as idle or done.
    public static func dialog(on screen: String) -> String? {
        let flat = screen.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return dialogs.first(where: { flat.range(of: $0.pattern, options: .regularExpression) != nil })?.name
    }

    public static func evaluate(kind: String, screen: String) -> ScreenVerdict {
        // Terminals wrap lines anywhere, so dialogs are matched on whitespace-collapsed text.
        let flat = screen.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        if let dialog = dialogs.first(where: { flat.range(of: $0.pattern, options: .regularExpression) != nil }) {
            return .dialog(dialog.name)
        }
        var trimmed = screen
        while let last = trimmed.last, last.isWhitespace { trimmed.removeLast() }
        let lines = trimmed.components(separatedBy: "\n")
        let plain: Bool
        switch kind {
        case "claude": plain = claudeInput(lines)
        case "codex": plain = codexInput(lines)
        case "omp": plain = ompInput(lines)
        case "grok": plain = grokInput(lines)
        default: plain = false
        }
        return plain ? .ready : .unrecognized
    }

    private static func matches(_ line: String, _ pattern: String) -> Bool {
        line.range(of: pattern, options: .regularExpression) != nil
    }

    /// `❯` line right under the last-but-one `─` rule (which may carry a session title), status bar below.
    private static func claudeInput(_ lines: [String]) -> Bool {
        let rules = lines.indices.filter { matches(lines[$0], #"^─{20,}(?: .+ ─+)?\s*$"#) }
        guard rules.count >= 2 else { return false }
        let top = rules[rules.count - 2], bottom = rules[rules.count - 1]
        return bottom - top >= 2 && bottom - top <= 12 && lines[top + 1].hasPrefix("❯") && lines.count - bottom <= 6
    }

    /// Last `› ` field without numbered options, followed by Codex's footer.
    private static func codexInput(_ lines: [String]) -> Bool {
        guard let index = lines.lastIndex(where: { matches($0, #"^\s*› "#) }),
              matches(lines[index], #"^› "#), !matches(lines[index], #"^› \d+[.)](?:\s|$)"#) else { return false }
        return lines[(index + 1)...].contains { line in
            matches(line, #"← for agents|\? for shortcuts"#) ||
                matches(line, #"^\s+GPT-[\w.-]+(?:\s+[\w-]+)*\s+·\s+~/"#) ||
                matches(line, #"^\s+.*⚠\s+\d+\s+warnings\b"#)
        }
    }

    /// omp: editor framed by a model/context rule (`… ─── 53.9%/500K`) and a closing `╰─` as the last line.
    private static func ompInput(_ lines: [String]) -> Bool {
        guard let last = lines.last, matches(last, #"^╰─\s*$"#) else { return false }
        let bottom = lines.count - 1
        guard let top = lines[..<bottom].lastIndex(where: { matches($0, #"─{10,}.*\d+(?:\.\d+)?%/\d+[KM]"#) }) else { return false }
        return bottom - top >= 1 && bottom - top <= 10
    }

    /// Grok: last `╭─╮` box whose first line is `│ ❯`, closed by a `╰─ … Grok … ╯` rule, then the shortcut footer.
    private static func grokInput(_ lines: [String]) -> Bool {
        guard let bottom = lines.lastIndex(where: { matches($0, #"^\s*╰─.*Grok.*╯\s*$"#) }),
              let top = lines[..<bottom].lastIndex(where: { matches($0, #"^\s*╭─{10,}╮\s*$"#) }),
              bottom - top >= 2, bottom - top <= 12, matches(lines[top + 1], #"^\s*│ ❯"#) else { return false }
        return lines[(bottom + 1)...].contains { matches($0, #"Shift\+Tab:mode|Ctrl\+\.:shortcuts"#) }
    }
}

// MARK: - Client

public enum SendResult: Equatable, Sendable {
    case delivered
    case agentGone
    case agentChanged
    case agentBlocked
    case unsupported
    case dialog(String)
    case unrecognizedScreen
    case failed(String)

    public var message: String {
        switch self {
        case .delivered: L("sent", pl: "wysłano")
        case .agentGone: L("the agent is no longer in this pane", pl: "agenta już nie ma w tym panelu")
        case .agentChanged: L("a different agent runs in this pane now", pl: "w panelu działa teraz inny agent")
        case .agentBlocked: L("the agent is waiting for a decision — answer it in Herdr first", pl: "agent czeka na decyzję — najpierw odpowiedz mu w Herdr")
        case .unsupported: L("this kind of agent is not supported", pl: "ten rodzaj agenta nie jest obsługiwany")
        case .dialog: L("a decision dialog is on the agent's screen — not sent", pl: "na ekranie agenta jest okno decyzji — nie wysłano")
        case .unrecognizedScreen: L("the agent's screen does not look like its plain input box — not sent", pl: "ekran agenta nie wygląda na zwykłe pole wpisywania — nie wysłano")
        case .failed(let message): message
        }
    }
}

public struct HerdrClient: Sendable {
    /// `hc`: terminals and agents.
    public let executablePath: String
    /// `herdr-app`: the window (pane names, focus).
    public let appPath: String
    private let runner: CommandRunning

    public init(executablePath: String? = nil, appPath: String? = nil,
                environment: [String: String] = ProcessInfo.processInfo.environment,
                runner: CommandRunning = ProcessRunner()) {
        self.runner = runner
        // A menu bar app has no ~/.local/bin in PATH.
        let bin = NSHomeDirectory() + "/.local/bin/"
        self.executablePath = [executablePath, environment["HC_PATH"]].compactMap { $0 }.first { !$0.isEmpty } ?? bin + "hc"
        self.appPath = [appPath, environment["HERDR_APP_PATH"]].compactMap { $0 }.first { !$0.isEmpty } ?? bin + "herdr-app"
    }

    public func agents() async throws -> [HerdrAgent] {
        let output = try await run(["ls", "--json"])
        guard output.exitCode == 0 else { throw HerdrError.unexpected("hc ls: \(HerdrParse.errorLine(output))") }
        // Pane names are a bonus: without the window the list still works.
        let window = (try? await runner.run(executable: appPath, arguments: ["ls"])).flatMap { $0.exitCode == 0 ? HerdrParse.window($0.stdout) : nil } ?? [:]
        return try HerdrParse.agents(output.stdout, window: window)
    }

    /// Re-validates the agent, checks its screen for a decision dialog, then sends; hc presses Enter itself.
    public func send(_ text: String, to expected: HerdrAgent) async -> SendResult {
        guard expected.supported else { return .unsupported }
        guard !text.hasPrefix("-"), !text.isEmpty, HerdrParse.isAddress(expected.paneID) else {
            return .failed(L("invalid message or terminal", pl: "nieprawidłowa wiadomość albo terminal"))
        }
        do {
            let current = try await run(["get", expected.paneID, "--json"])
            guard current.exitCode == 0, let agent = HerdrParse.agent(current.stdout) else { return .agentGone }
            guard agent.kind == expected.kind else { return .agentChanged }
            if agent.status == .blocked { return .agentBlocked }
            guard agent.reachable else { return .failed(L("unknown agent state", pl: "nieznany stan agenta")) }

            let screen = try await run(["read", expected.paneID])
            guard screen.exitCode == 0 else { return .failed(L("cannot read the agent's screen", pl: "nie można odczytać ekranu agenta")) }
            if let dialog = ScreenGuard.dialog(on: String(screen.stdout.suffix(4000))) { return .dialog(dialog) }

            let sent = try await run(["send", expected.paneID, text])
            if sent.exitCode == 0 { return .delivered }
            let line = HerdrParse.errorLine(sent)
            return line.localizedCaseInsensitiveContains("blocked") ? .agentBlocked : .failed("hc send: \(line)")
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Names the agents' panes in the Herdr window. An empty name clears it. Returns a problem per agent that did not get its name.
    public func rename(_ changes: [(agent: HerdrAgent, name: String)]) async -> [String: String] {
        var problems = AgentName.problems(Dictionary(changes.map { ($0.agent.paneID, $0.name) }, uniquingKeysWith: { $1 }))
        for change in changes where problems[change.agent.paneID] == nil {
            guard let pane = change.agent.appPane else {
                problems[change.agent.paneID] = L("not shown in a Herdr tab", pl: "nie jest pokazany w karcie Herdr"); continue
            }
            let args = #"{"pane":"\#(pane)","name":"\#(AgentName.normalize(change.name))"}"#
            do {
                let output = try await runner.run(executable: appPath, arguments: ["do", "pane.rename", args])
                if output.exitCode != 0 { problems[change.agent.paneID] = "pane.rename: \(HerdrParse.errorLine(output))" }
            } catch {
                problems[change.agent.paneID] = error.localizedDescription
            }
        }
        return problems
    }

    /// Brings the agent's pane to the front in Herdr, so it can be told apart from its neighbours.
    @discardableResult
    public func focus(_ agent: HerdrAgent) async -> Bool {
        let args = #"{"terminal":"\#(agent.paneID)"}"#
        return (try? await runner.run(executable: appPath, arguments: ["do", "pane.focus", args]))?.exitCode == 0
    }

    private func run(_ arguments: [String]) async throws -> CommandOutput {
        do {
            return try await runner.run(executable: executablePath, arguments: arguments)
        } catch TskError.executableMissing(let path) {
            throw HerdrError.missing(path)
        }
    }
}

// MARK: - Messages

/// One-line prompts: a newline would submit early, and the agent reads the details from tsk itself.
public enum AgentMessage {
    /// Agents are told how to react to these in their instructions, so the wording is a contract per language.
    /// Nil for actions that tell no agent (see `TaskAction.notifiesAgent`).
    /// `commented`: agree or accept saved the typed text as the last reply line, so the agent must read it.
    public static func decision(_ action: TaskAction, task: TskTask, commented: Bool = false, language: Language = .current) -> String? {
        let prefix = language.replyPrefix
        // A reply in tsk's own fields (`tsk reply`) is not a notes line.
        let native = task.answersNatively
        switch language {
        case .pl:
            let verdict: String? = switch action {
            case .agree: commented ? "zgoda z uwagami \(whereText(native, prefix, .pl)), status ready" : "zgoda, status ready"
            case .accept: commented ? "zaakceptowane z uwagami \(whereText(native, prefix, .pl)), status done" : "zaakceptowane, status done"
            case .reply: "odpowiedź \(whereText(native, prefix, .pl)), status ready"
            case .sendBack: "uwagi do poprawki \(whereText(native, prefix, .pl)), status ready"
            case .toDo, .archive: nil
            }
            guard let verdict else { return nil }
            return "tsk: \(task.id) „\(oneLine(task.title))” — gracz: \(verdict). Szczegóły: tsk list \(task.id) --json"
        case .en:
            let verdict: String? = switch action {
            case .agree: commented ? "approved with a comment \(whereText(native, prefix, .en)), status ready" : "approved, status ready"
            case .accept: commented ? "accepted with a comment \(whereText(native, prefix, .en)), status done" : "accepted, status done"
            case .reply: "reply \(whereText(native, prefix, .en)), status ready"
            case .sendBack: "changes requested \(whereText(native, prefix, .en)), status ready"
            case .toDo, .archive: nil
            }
            guard let verdict else { return nil }
            return "tsk: \(task.id) “\(oneLine(task.title))” — user: \(verdict). Details: tsk list \(task.id) --json"
        }
    }

    public static func discussion(_ tasks: [TskTask], language: Language = .current) -> String {
        let reads = tasks.map { "tsk list \($0.id) --json" }.joined(separator: "; ")
        switch language {
        case .pl:
            let list = tasks.map { "\($0.id) „\(oneLine($0.title))”" }.joined(separator: ", ")
            let noun = tasks.count == 1 ? "zadanie" : "zadania"
            return "tsk: gracz prosi o omówienie i realizację: \(list). Przeczytaj \(noun) (\(reads)) i zaproponuj plan, zanim zaczniesz."
        case .en:
            let list = tasks.map { "\($0.id) “\(oneLine($0.title))”" }.joined(separator: ", ")
            let noun = tasks.count == 1 ? "the task" : "the tasks"
            return "tsk: user asks to discuss and carry out: \(list). Read \(noun) (\(reads)) and propose a plan before you start."
        }
    }

    /// Where the agent finds the user's words: the last notes line, or the replies tsk keeps itself.
    private static func whereText(_ native: Bool, _ prefix: String, _ language: Language) -> String {
        switch language {
        case .pl: native ? "w tsk (ostatnia odpowiedź w replies/feedback)" : "w notatkach (ostatnia linia \(prefix))"
        case .en: native ? "in tsk (last entry of replies/feedback)" : "in notes (last \(prefix) line)"
        }
    }

    private static func oneLine(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }
}

/// Agents sign the notes with `Herdr: $HC_TERMINAL_ID` when they hand a task to the user, so a reply goes back to them.
public enum AgentSender {
    static let prefix = "Herdr:"

    public static func isMarker(_ line: String) -> Bool {
        pane(line) != nil
    }

    /// The last signature wins: whoever asked most recently is waiting for the answer.
    public static func pane(in notes: String) -> String? {
        notes.components(separatedBy: .newlines).last { pane($0) != nil }.flatMap { pane($0) }
    }

    private static func pane(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(prefix) else { return nil }
        let value = trimmed.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        return HerdrParse.isAddress(value) ? value : nil
    }
}

/// herdr accepts `[a-z][a-z0-9_-]{0,31}`, unique per server. Typed names are lowercased, spaces become dashes.
public enum AgentName {
    static let invalidMessage = L("lowercase letters, digits, - or _ (up to 32), starting with a letter",
                                  pl: "małe litery bez polskich znaków, cyfry, - albo _ (do 32), na początku litera")
    static let takenMessage = L("another agent already has this name", pl: "inny agent ma już tę nazwę")

    public static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: #"\s+"#, with: "-", options: .regularExpression)
    }

    public static func isValid(_ name: String) -> Bool {
        name.range(of: #"^[a-z][a-z0-9_-]{0,31}$"#, options: .regularExpression) != nil
    }

    /// Drafts by pane: a malformed name, or one typed for two agents. Empty drafts clear and are fine.
    public static func problems(_ drafts: [String: String]) -> [String: String] {
        let names = drafts.mapValues(normalize)
        let counts = Dictionary(names.values.filter { !$0.isEmpty }.map { ($0, 1) }, uniquingKeysWith: +)
        return names.compactMapValues { name in
            if name.isEmpty { return nil }
            if !isValid(name) { return invalidMessage }
            return counts[name, default: 0] > 1 ? L("the same name twice", pl: "ta sama nazwa dwa razy") : nil
        }
    }

    /// Fills empty drafts with the folder name (`caissa`, `caissa-2`), avoiding every name already in use.
    public static func suggest(_ agents: [HerdrAgent], drafts: [String: String]) -> [String: String] {
        var result = drafts
        var taken = Set(drafts.values.map(normalize).filter { !$0.isEmpty })
        for agent in agents where normalize(result[agent.paneID] ?? "").isEmpty {
            let base = slug(agent.folder, fallback: agent.kind)
            var name = base, number = 2
            while taken.contains(name) { name = "\(base)-\(number)"; number += 1 }
            taken.insert(name)
            result[agent.paneID] = name
        }
        return result
    }

    static func slug(_ text: String, fallback: String) -> String {
        let folded = text.replacingOccurrences(of: "ł", with: "l").replacingOccurrences(of: "Ł", with: "L")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        var slug = folded.replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if slug.isEmpty { return fallback }
        if slug.first?.isLetter != true { slug = fallback + "-" + slug }
        return String(slug.prefix(28)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}

public enum AgentRanking {
    /// Agents working inside any of the tasks' projects first; desk tasks have no natural agent.
    public static func split(_ agents: [HerdrAgent], projects: [String?]) -> (matching: [HerdrAgent], others: [HerdrAgent]) {
        let roots = projects.compactMap { $0 }
        let order: (HerdrAgent) -> Int = { agent in
            switch agent.status {
            case .idle, .done: 0
            case .working: 1
            case .unknown: 2
            case .blocked: 3
            }
        }
        let sorted = agents.sorted { (order($0), $0.folder, $0.paneID) < (order($1), $1.folder, $1.paneID) }
        let matching = sorted.filter { agent in roots.contains { PathMatch.inside($0, agent.directory) } }
        return (matching, sorted.filter { agent in !matching.contains(agent) })
    }
}
