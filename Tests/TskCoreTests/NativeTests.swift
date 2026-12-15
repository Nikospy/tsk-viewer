import Foundation
import Testing
@testable import TskCore

// tsk 0.14+: a block's question and a review round in tsk's own fields.

private func output(_ task: TskTask) -> CommandOutput {
    CommandOutput(exitCode: 0, stdout: String(decoding: try! JSONEncoder().encode([task]), as: UTF8.self))
}
private actor Script: CommandRunning {
    var exchanges: [([String], CommandOutput)]
    init(_ exchanges: [([String], CommandOutput)]) { self.exchanges = exchanges }
    func run(executable: String, arguments: [String]) async throws -> CommandOutput {
        guard !exchanges.isEmpty else { throw TskError.launch("Nieoczekiwana komenda: \(arguments)") }
        let (expected, out) = exchanges.removeFirst()
        #expect(arguments == expected)
        return out
    }
    func exhausted() -> Bool { exchanges.isEmpty }
}
private let fetch = ["list", "T7", "--json"]
private let ok = CommandOutput(exitCode: 0)
private let block = TskBlock(why: "Która baza?", needs: "wybór", options: ["postgres (Recommended): szybciej", "sqlite"])
private func asked(_ replies: [TskReply] = [], status: TskStatus = .blocked) -> TskTask {
    TskTask(id: "T7", title: "Baza", status: status, notes: "Herdr: t1sz",
            block: TskBlock(why: block.why, needs: block.needs, options: block.options, replies: replies))
}

@Test func decodesRealTsk014Shape() throws {
    let json = #"""
    [{"id":"u","number":7,"title":"Baza","project":null,"status":"review","notes":"n","steps":[],
      "block":null,
      "review":{"round":2,"done":"Zrobiłem X","checks":[{"text":"testy","state":"passed"},{"text":"wygląd","state":"open"}],
                "next":"deploy","on":"you","by":"you","at":[1,2],"edited":false,"feedback":[],"answered":false},
      "activity":[],"future":{"x":1}}]
    """#
    let task = try #require(try JSONDecoder().decode([TskTask].self, from: Data(json.utf8)).first)
    #expect(task.review?.checks.map(\.state) == ["passed", "open"])
    #expect(task.answersNatively)
    // An odd shape of the new fields never hides the task.
    let odd = #"[{"number":8,"title":"x","status":"blocked","block":{"options":"zły typ"}}]"#
    let oddTask = try #require(try JSONDecoder().decode([TskTask].self, from: Data(odd.utf8)).first)
    #expect(oddTask.block == nil && !oddTask.answersNatively)
    // Notes-only tasks, as agents wrote them before tsk 0.14.
    #expect(!TskTask(id: "T1", title: "x", status: .blocked, notes: "Pytanie?\n- A\n- B").answersNatively)
}

@Test func nativeOptionsBecomeAQuestion() throws {
    let q = try #require(QuestionParser.native(block))
    #expect(q.text == "Która baza? — wybór")
    #expect(q.options.map(\.label) == ["postgres", "sqlite"])
    #expect(q.options[0].recommended && q.options[0].detail == "szybciej")
    #expect(QuestionParser.native(TskBlock(why: "Bez opcji?")) == nil)
}

@Test func nativeReplyGoesThroughTskReplyNotNotes() async throws {
    let answered = asked([TskReply(by: "you", text: "postgres")])
    let done = TskTask(id: "T7", title: "Baza", status: .ready, notes: "Herdr: t1sz")
    let script = Script([
        (fetch, output(asked())),
        (["reply", "T7", "--", "postgres"], ok),
        (fetch, output(answered)),
        (fetch, output(answered)),
        (["status", "T7", "ready"], ok),
        (fetch, output(done)),
    ])
    let result = await TaskActionService(client: TskClient(environment: [:], runner: script)).perform(.reply, on: asked(), reply: "postgres")
    #expect(result.outcome == .completed)
    #expect(await script.exhausted())
}

@Test func nativeReplyNotSeenIsNotWrittenAndNeverRetried() async throws {
    let script = Script([
        (fetch, output(asked())),
        (["reply", "T7", "--", "postgres"], CommandOutput(exitCode: 3, stderr: "store I/O")),
        (fetch, output(asked())),
    ])
    let result = await TaskActionService(client: TskClient(environment: [:], runner: script)).perform(.reply, on: asked(), reply: "postgres")
    #expect(result.outcome == .notWritten)
    #expect(await script.exhausted())
}

@Test func checksAreMarkedAndConfirmed() async throws {
    let review = { (state: String) in
        TskTask(id: "T7", title: "Baza", status: .review, review: TskReview(done: "X", checks: [TskCheck(text: "testy", state: state)]))
    }
    let script = Script([
        (fetch, output(review("open"))),
        (["checks", "T7", "set", "1", "passed"], ok),
        (fetch, output(review("passed"))),
    ])
    let result = await TaskActionService(client: TskClient(environment: [:], runner: script)).setCheck(1, to: "passed", on: review("open"))
    #expect(result.outcome == .completed && result.task?.review?.checks.first?.state == "passed")
}

@Test func nativeHandOverAndMessage() {
    let notes = "Czeka: obejrzyj /Users/admin/a.png\nHerdr: t1sz"
    let h = HandOver.native(TskReview(done: "Zrobiłem X", checks: [TskCheck(text: "testy")], next: "deploy"), notes: notes)
    #expect(h.done == "Zrobiłem X" && h.waiting == "obejrzyj /Users/admin/a.png" && h.next == "deploy")
    #expect(h.checks.count == 1 && h.paths == ["/Users/admin/a.png"] && h.rest == "Herdr: t1sz")
    #expect(AgentMessage.decision(.reply, task: asked(), language: .pl)?.contains("w tsk (ostatnia odpowiedź w replies/feedback)") == true)
    #expect(AgentMessage.decision(.reply, task: TskTask(id: "T1", title: "x", status: .blocked), language: .pl)?.contains("(ostatnia linia Odp:)") == true)
}

@Test func searchKeepsMatchingTopicOrTasks() throws {
    func task(_ n: Int, _ title: String, _ project: String) throws -> TskTask {
        try JSONDecoder().decode(TskTask.self, from: Data(#"{"id":"T\#(n)","title":"\#(title)","status":"review","project":"\#(project)"}"#.utf8))
    }
    let groups = TaskGrouping.groups([
        try task(1, "Ekran logowania", "/x/resitmation-new"),
        try task(2, "Inne", "/x/resitmation-new"),
        try task(3, "Zażółć gęślą jaźń", "/x/caissa"),
    ])
    #expect(TaskGrouping.filter(groups, query: "resit").map { $0.tasks.count } == [2])
    #expect(TaskGrouping.filter(groups, query: "zazolc").flatMap { $0.tasks.map(\.id) } == ["T3"])
    #expect(TaskGrouping.filter(groups, query: "T1").flatMap { $0.tasks.map(\.id) } == ["T1"])
    #expect(TaskGrouping.filter(groups, query: "  ").count == 2)
    #expect(TaskGrouping.filter(groups, query: "brak").isEmpty)
}
