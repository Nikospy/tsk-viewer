import Foundation
import Testing
@testable import TskCore

private func screen(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "txt", subdirectory: "Fixtures/screens"))
    return try String(contentsOf: url, encoding: .utf8)
}

private actor HerdrScript: CommandRunning {
    var replies: [([String], CommandOutput)]
    var calls: [[String]] = []
    init(_ replies: [([String], CommandOutput)]) { self.replies = replies }
    func run(executable: String, arguments: [String]) async throws -> CommandOutput {
        calls.append(arguments)
        guard !replies.isEmpty else { throw TskError.launch("Nieoczekiwana komenda: \(arguments)") }
        let (expected, output) = replies.removeFirst()
        #expect(arguments == expected)
        return output
    }
    func sent() -> [[String]] { calls }
}

private func getJSON(address: String = "t1sz", app: String = "claude-code", state: String = "idle",
                     live: String = "live", cwd: String = "/Users/admin/dev/active/caissa") -> String {
    #"{"address":"\#(address)","cwd":"\#(cwd)","state":"\#(live)","status":{"app":"\#(app)","state":"\#(state)"},"foreground":{"cwd":"\#(cwd)"},"future":1}"#
}

private let claude = HerdrAgent(paneID: "t1sz", terminalID: "t1sz", kind: "claude", status: .idle,
                                cwd: "/Users/admin/dev/active/caissa")
private let get = ["get", "t1sz", "--json"]
private let read = ["read", "t1sz"]
private func client(_ script: HerdrScript) -> HerdrClient {
    HerdrClient(executablePath: "/hc", appPath: "/herdr-app", environment: [:], runner: script)
}

@Test func parsesAgentListTolerantly() throws {
    let ls = #"""
    {"machines":[],"terminals":[
     {"address":"t1sz","agent":"claude-code","cwd":"/Users/admin/dev/active/caissa","state":"live","status":"idle","where":"caissa / 2"},
     {"address":"openbot/t7","agent":"codex","cwd":"/srv","state":"live","status":"weird"},
     {"address":"t8s","agent":"zsh","cwd":"/x","state":"live","turn":4},
     {"address":"t9","agent":"claude-code","cwd":"/x","state":"finished","status":"done"},
     {"address":1}]}
    """#
    let window = HerdrParse.window(#"{"spaces":[{"tabs":[{"terminals":[{"terminal":"t1sz","pane":"p1","name":"rozkmina"}]}]}]}"#)
    let agents = try HerdrParse.agents(ls, window: window)
    #expect(agents.map(\.paneID) == ["t1sz", "openbot/t7"])
    #expect(agents[0].kind == "claude" && agents[0].name == "rozkmina" && agents[0].appPane == "p1" && agents[0].title == "caissa / 2")
    #expect(agents[1].status == .unknown && agents[1].appPane == nil)
    #expect(throws: HerdrError.self) { try HerdrParse.agents(#"{"result":{}}"#) }
}

@Test(arguments: [
    ("claude", "claude-bez-dialogu"), ("claude", "claude-bez-dialogu-2"), ("claude", "claude-bez-dialogu-3"),
    ("claude", "claude-bez-dialogu-auto-podpowiedz"), ("claude", "claude-pracuje"), ("claude", "claude-ramka-z-tytulem"),
    ("codex", "codex-bez-dialogu"), ("codex", "codex-bez-dialogu-waski"), ("codex", "codex-pracuje"),
    ("omp", "omp-bez-dialogu"), ("grok", "grok-bez-dialogu"),
])
func plainInputBoxesAreReady(kind: String, name: String) throws {
    #expect(ScreenGuard.evaluate(kind: kind, screen: try screen(name)) == .ready)
}

@Test(arguments: [
    ("claude", "claude-akceptacja-planu-auto", "claude_akceptacja_planu"),
    ("claude", "claude-akceptacja-planu", "claude_wyjscie_z_planu"),
    ("claude", "claude-zaufanie-folderu", "claude_zaufanie_folderu"),
    ("codex", "codex-zaufanie-folderu", "codex_zaufanie_folderu"),
    ("codex", "codex-limit-tygodniowy", "codex_limit"),
])
func knownDialogsBlockTheSend(kind: String, name: String, dialog: String) throws {
    #expect(ScreenGuard.evaluate(kind: kind, screen: try screen(name)) == .dialog(dialog))
}

@Test func unknownScreensAndKindsAreNeverReady() throws {
    // Another agent's input box, a cut-off omp editor, a Grok box without its footer, an unknown kind.
    #expect(ScreenGuard.evaluate(kind: "grok", screen: try screen("claude-bez-dialogu")) == .unrecognized)
    let omp = try screen("omp-bez-dialogu").trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(ScreenGuard.evaluate(kind: "omp", screen: String(omp[..<omp.range(of: "╰─", options: .backwards)!.lowerBound])) == .unrecognized)
    let grok = try screen("grok-bez-dialogu").replacingOccurrences(of: "Shift+Tab:mode  │  Ctrl+.:shortcuts", with: "")
    #expect(ScreenGuard.evaluate(kind: "grok", screen: grok) == .unrecognized)
    #expect(ScreenGuard.evaluate(kind: "gemini", screen: try screen("claude-bez-dialogu")) == .unrecognized)
}

@Test func sendRevalidatesReadsScreenThenSends() async throws {
    let script = HerdrScript([
        (get, CommandOutput(exitCode: 0, stdout: getJSON())),
        (read, CommandOutput(exitCode: 0, stdout: try screen("claude-bez-dialogu"))),
        (["send", "t1sz", "tsk: T4 gotowe"], CommandOutput(exitCode: 0)),
    ])
    #expect(await client(script).send("tsk: T4 gotowe", to: claude) == .delivered)
}

@Test func sendStopsBeforeTypingWhenAnythingIsOff() async throws {
    // Same address, another program now.
    let changed = HerdrScript([(get, CommandOutput(exitCode: 0, stdout: getJSON(app: "codex")))])
    #expect(await client(changed).send("tsk", to: claude) == .agentChanged)

    let blocked = HerdrScript([(get, CommandOutput(exitCode: 0, stdout: getJSON(state: "blocked")))])
    #expect(await client(blocked).send("tsk", to: claude) == .agentBlocked)

    let gone = HerdrScript([(get, CommandOutput(exitCode: 1, stderr: "no terminal t1sz"))])
    #expect(await client(gone).send("tsk", to: claude) == .agentGone)

    let finished = HerdrScript([(get, CommandOutput(exitCode: 0, stdout: getJSON(live: "finished")))])
    #expect(await client(finished).send("tsk", to: claude) == .agentGone)

    // Reported done, but the screen shows plan approval: Enter would approve it.
    let dialog = HerdrScript([
        (get, CommandOutput(exitCode: 0, stdout: getJSON(state: "done"))),
        (read, CommandOutput(exitCode: 0, stdout: try screen("claude-akceptacja-planu-auto"))),
    ])
    #expect(await client(dialog).send("tsk", to: claude) == .dialog("claude_akceptacja_planu"))

    let dash = HerdrScript([])
    #expect(await client(dash).send("-rf", to: claude) == .failed("invalid message or terminal"))
    #expect(await dash.sent().isEmpty)

    let old = HerdrAgent(paneID: "w5Q:p9", terminalID: "t", kind: "claude", status: .idle, cwd: "/")
    #expect(await client(HerdrScript([])).send("tsk", to: old) == .failed("invalid message or terminal"))
}

@Test func sendRefusalIsReported() async throws {
    let script = HerdrScript([
        (get, CommandOutput(exitCode: 0, stdout: getJSON(state: "working"))),
        (read, CommandOutput(exitCode: 0, stdout: try screen("claude-pracuje"))),
        (["send", "t1sz", "tsk"], CommandOutput(exitCode: 1, stderr: "t1sz is blocked: a person must answer it")),
    ])
    #expect(await client(script).send("tsk", to: claude) == .agentBlocked)
}

@Test func messagesAreSingleLineAndPointAtTsk() {
    let task = TskTask(id: "T4", title: "Odświeżyć\ncaissa-state.md", project: "/x/caissa", status: .ready)
    #expect(AgentMessage.decision(.accept, task: task, language: .pl)
        == "tsk: T4 „Odświeżyć caissa-state.md” — gracz: zaakceptowane, status done. Szczegóły: tsk list T4 --json")
    #expect(AgentMessage.decision(.sendBack, task: task, language: .en)
        == "tsk: T4 “Odświeżyć caissa-state.md” — user: changes requested in notes (last Reply: line), status ready. Details: tsk list T4 --json")
    #expect(AgentMessage.decision(.reply, task: task, language: .pl)?.contains("(ostatnia linia Odp:)") == true)
    #expect(AgentMessage.decision(.agree, task: task, language: .pl)?.contains("gracz: zgoda, status ready.") == true)
    #expect(AgentMessage.decision(.agree, task: task, commented: true, language: .pl)?
        .contains("gracz: zgoda z uwagami w notatkach (ostatnia linia Odp:), status ready.") == true)
    #expect(AgentMessage.decision(.accept, task: task, commented: true, language: .en)?
        .contains("user: accepted with a comment in notes (last Reply: line), status done.") == true)
    // Open tasks have no agent and closing tells nobody: these actions have no message at all.
    for language in Language.allCases {
        #expect(AgentMessage.decision(.toDo, task: task, language: language) == nil)
        #expect(AgentMessage.decision(.archive, task: task, language: language) == nil)
    }
    for language in Language.allCases {
        let many = AgentMessage.discussion([task, TskTask(id: "T5", title: "Poprawki", status: .ready)], language: language)
        #expect(!many.contains("\n") && many.hasPrefix("tsk: ") && many.contains("tsk list T5 --json"))
    }
}

@Test func languageFollowsSettingThenSystem() {
    #expect(Language.resolve(setting: "en", preferred: ["pl-PL"]) == .en)
    #expect(Language.resolve(setting: "system", preferred: ["pl-PL", "en-GB"]) == .pl)
    #expect(Language.resolve(setting: nil, preferred: ["de-DE", "pl-PL"]) == .en)
    #expect(Language.resolve(setting: nil, preferred: []) == .en)
}

@Test func projectAgentsComeFirst() throws {
    // The temporary directory sits behind the /var → /private/var symlink, like /tmp → /private/tmp.
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("tsk-viewer-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: base) }
    for folder in ["caissa/sub", "cai", "inny"] {
        try FileManager.default.createDirectory(at: base.appendingPathComponent(folder), withIntermediateDirectories: true)
    }
    let real = PathMatch.resolved(base.path)
    #expect(real != base.path)
    let inProject = HerdrAgent(paneID: "w1:p1", terminalID: "a", kind: "claude", status: .working, cwd: real + "/caissa/sub")
    let idleElsewhere = HerdrAgent(paneID: "w1:p2", terminalID: "b", kind: "omp", status: .idle, cwd: real + "/inny")
    let split = AgentRanking.split([idleElsewhere, inProject], projects: [base.path + "/caissa", nil])
    #expect(split.matching == [inProject])
    #expect(split.others == [idleElsewhere])
    #expect(!PathMatch.inside(base.path + "/cai", real + "/caissa"))
}

@Test func senderIsTheLastValidSignatureInTheNotes() {
    let notes = """
    Herdr: t1
    Which option?
    - A
    Herdr: openbot/t5y3
    Odp: B
    Herdr: not-a-terminal
    Herdr: w5Q:p3
    """
    #expect(AgentSender.pane(in: notes) == "openbot/t5y3")
    #expect(AgentSender.pane(in: "no signature") == nil)
    #expect(AgentSender.isMarker("  Herdr: t2a "))
    #expect(!AgentSender.isMarker("Herdr: wkrótce"))
}

@Test func renameNamesWindowPanes() async {
    let ok = CommandOutput(exitCode: 0, stdout: "")
    let a = HerdrAgent(paneID: "t1", terminalID: "t1", kind: "claude", status: .idle, cwd: "/tmp", name: "alfa", appPane: "p1")
    let hidden = HerdrAgent(paneID: "t2", terminalID: "t2", kind: "codex", status: .idle, cwd: "/tmp")
    let c = HerdrAgent(paneID: "t3", terminalID: "t3", kind: "grok", status: .idle, cwd: "/tmp", appPane: "p3")
    let script = HerdrScript([
        (["do", "pane.rename", #"{"pane":"p1","name":"beta"}"#], ok),
        (["do", "pane.rename", #"{"pane":"p3","name":"code-reviewer"}"#], CommandOutput(exitCode: 1, stderr: "no such pane")),
    ])
    let problems = await client(script).rename([(a, "beta"), (hidden, "gamma"), (c, " Code reviewer "), (c.renamed("t4"), "żółw")])
    #expect(Set(problems.keys) == ["t2", "t3", "t4"])
    #expect(await script.calls.count == 2)
}

@Test func namesAreCheckedSuggestedAndKeptUnique() {
    #expect(AgentName.problems(["a": "caissa", "b": "Caissa", "c": "", "d": "2fast"]).keys.sorted() == ["a", "b", "d"])
    let agents = ["/x/caissa", "/x/caissa", "/x/Łódź Projekt", "/x/10x-app"].enumerated().map {
        HerdrAgent(paneID: "w1:p\($0.offset)", terminalID: "t", kind: "claude", status: .idle, cwd: $0.element)
    }
    let names = AgentName.suggest(agents, drafts: ["w1:p0": "", "w1:p1": "", "w1:p9": "caissa"])
    #expect(names["w1:p0"] == "caissa-2")
    #expect(names["w1:p1"] == "caissa-3")
    #expect(names["w1:p2"] == "lodz-projekt")
    #expect(names["w1:p3"] == "claude-10x-app")
    #expect(names.values.allSatisfy { AgentName.isValid($0) })
}

private extension HerdrAgent {
    func renamed(_ pane: String) -> HerdrAgent {
        HerdrAgent(paneID: pane, terminalID: terminalID, kind: kind, status: status, cwd: cwd, name: name, appPane: appPane)
    }
}
