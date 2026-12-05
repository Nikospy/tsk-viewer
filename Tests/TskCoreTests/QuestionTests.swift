import Foundation
import Testing
@testable import TskCore

// Shapes copied from real blocked tasks on the board (2026-12-05).

private let single = """
**Łapanie błędów:** Jak łapiemy błędy i braki w aplikacji?
- Ty klikasz, ja zbieram (Recommended): Testujesz produkcję na telefonie i wrzucasz uwagi.
- Agent przeszukuje sam: Agent przechodzi ekran po ekranie na lokalu demo (390 px).
- Oba naraz: Ty testujesz produkcję, a w tle agent przeszukuje lokal demo.
Rekomendacja: Ty klikasz, ja zbieram

Pytanie z rozmowy bez odpowiedzi przez 2 min. Odpowiedz tutaj albo w terminalu.
Herdr: w61:p1
"""

@Test func parsesOneQuestionAndKeepsTheRest() {
    let parsed = QuestionParser.parse(single)
    #expect(parsed.questions.count == 1)
    let q = parsed.questions[0]
    #expect(q.header == "Łapanie błędów")
    #expect(q.text == "Jak łapiemy błędy i braki w aplikacji?")
    #expect(q.options.map(\.label) == ["Ty klikasz, ja zbieram", "Agent przeszukuje sam", "Oba naraz"])
    #expect(q.recommendedIDs == [0])
    #expect(!q.multiple)
    #expect(!parsed.rest.contains("Rekomendacja"))
    #expect(parsed.rest.hasPrefix("Pytanie z rozmowy"))
    #expect(QuestionParser.reply(parsed.questions, picks: [0: [1]]) == "Łapanie błędów: Agent przeszukuje sam")
}

@Test func labelWithColonAndLowercaseStaysWhole() {
    let notes = """
    **Miniatura:** Którą bierzesz?
    - A: hasło + wtyczka (Recommended): Po lewej przekreślone „Don't describe it.”
    - B: wynik pracy agenta: U góry „Point at the thing.”
    - C: ciemna typografia: Czarne tło.
    """
    let q = QuestionParser.parse(notes).questions[0]
    #expect(q.options.map(\.label) == ["A: hasło + wtyczka", "B: wynik pracy agenta", "C: ciemna typografia"])
}

@Test func plainQuestionAndRecommendationLineWithoutMark() {
    let notes = """
    Wszystko gotowe do startu. Od którego projektu zaczynamy optymalizację?
    - swc-next: 23 uczestników, lider ×1.30
    - monty: 37 uczestników, lider ×2.77
    - oba równolegle: dwie karty Herdra
    Rekomendacja: swc-next.
    Założenie: brak odpowiedzi — przygotowuję swc-next.
    """
    let parsed = QuestionParser.parse(notes)
    let q = parsed.questions[0]
    #expect(q.header == nil)
    #expect(q.options.map(\.label) == ["swc-next", "monty", "oba równolegle"])
    #expect(q.recommendedIDs == [0])
    #expect(parsed.rest.hasPrefix("Założenie:"))
    #expect(QuestionParser.reply(parsed.questions, picks: [0: [0]], comment: " szybko ") == "swc-next — szybko")
}

@Test func severalQuestionsAndMultipleRecommended() {
    let notes = """
    **Poprawki v1:** Które poprawki zrobić w filmie v1?
    - „Tylko jak?” (Recommended): Zamiast „Tylko od kogo?”.
    - Opisy decydują (Recommended): Wyjaśnia, na jakiej podstawie.
    - Pierwszy krok na końcu: Dodać, gdzie podłączyć serwery.

    **Brak tabletu:** Po jakim czasie strona ma przestać przyjmować zamówienia?
    - Po 1 minucie (Rekomendowane): Krótkie zacięcie Wi-Fi nic nie zamyka.
    - Po 2 minutach: Odporniejsze na słabe Wi-Fi.
    Rekomendacja: Po 1 minucie
    """
    let parsed = QuestionParser.parse(notes)
    #expect(parsed.questions.count == 2)
    #expect(parsed.questions[0].multiple)
    #expect(parsed.questions[0].recommendedIDs == [0, 1])
    #expect(parsed.questions[1].recommendedIDs == [0])
    #expect(parsed.rest.isEmpty)
    #expect(QuestionParser.reply(parsed.questions, picks: [0: [0, 1], 1: [1]])
            == "Poprawki v1: „Tylko jak?” + Opisy decydują; Brak tabletu: Po 2 minutach")
    // Every question needs an answer before the reply exists.
    #expect(QuestionParser.reply(parsed.questions, picks: [0: [0]]) == nil)
}

@Test func ordinaryListsAreNotQuestions() {
    let notes = """
    Zrobione:
    - protokół i adaptery
    - testy
    ## Kroki
    - a
    - b
    """
    let parsed = QuestionParser.parse(notes)
    #expect(parsed.questions.isEmpty)
    #expect(parsed.rest == notes)
}

@Test func readsContextFromNotes() {
    let notes = """
    Od: claude (sesja o audycie)
    Cel: „koniecznie musimy wdrozyc caly system”
    Pytanie z rozmowy bez odpowiedzi przez 60 s. Sesja jest poza Herdrem, więc odpowiedź stąd do niej nie wróci: `claude --resume 0b5923c0-8959-49c0-8b5a-8c1e6ed39173` w `/Users/admin/vaults/ssh`.
    Założenie: nic nie usuwam bez odpowiedzi.
    """
    let c = NoteContext.read(notes)
    #expect(c.fromConversation && c.outsideHerdr)
    #expect(c.resumeCommand == "claude --resume 0b5923c0-8959-49c0-8b5a-8c1e6ed39173")
    #expect(c.resumeFolder == "/Users/admin/vaults/ssh")
    #expect(c.assumption == "nic nie usuwam bez odpowiedzi.")
    #expect(c.goal == "„koniecznie musimy wdrozyc caly system”")
    #expect(c.from == "claude (sesja o audycie)")
}

@Test func healthSignals() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let old = now.addingTimeInterval(-10 * 86_400)
    #expect(TaskHealth.signals(notes: "Sesja jest poza Herdrem\nZałożenie: x", status: .blocked, updated: old,
                               livePanes: [], now: now) == [.outsideHerdr, .assumed, .stale(days: 10)])
    #expect(TaskHealth.signals(notes: "Herdr: w1:p2", status: .blocked, updated: now, livePanes: ["w1:p3"], now: now) == [.agentGone])
    #expect(TaskHealth.signals(notes: "Herdr: w1:p2", status: .blocked, updated: now, livePanes: ["w1:p2"], now: now).isEmpty)
    // Herdr unreadable: no pane counts as gone.
    #expect(TaskHealth.signals(notes: "Herdr: w1:p2", status: .review, updated: now, livePanes: nil, now: now).isEmpty)
    #expect(TaskHealth.signals(notes: "Założenie: x", status: .ready, updated: old, livePanes: nil, now: now).isEmpty)
}

@Test func parserSurvivesOddInput() {
    for notes in ["", "- ", "-\n-", "**:**\n- a\n- b", "?\n- : \n- :x", String(repeating: "- x: y\n", count: 500)] {
        _ = QuestionParser.parse(notes)
        _ = NoteContext.read(notes)
    }
}

@Test func readsHandOver() throws {
    let notes = """
    Wynik: wiadomo, które timeouty były za niskim limitem.
    Zrobione: research w /Users/admin/dev/x/research.md, main ebcae67.
    Herdr: w5Q:p4N
    Czeka: decyzja gracza o limitach, lista: /Users/admin/dev/x/lista.md.
    """
    let h = try #require(HandOver.read(notes))
    #expect(h.waiting == "decyzja gracza o limitach, lista: /Users/admin/dev/x/lista.md.")
    #expect(h.done == "research w /Users/admin/dev/x/research.md, main ebcae67.")
    #expect(h.paths == ["/Users/admin/dev/x/lista.md", "/Users/admin/dev/x/research.md"])
    #expect(h.rest == "Wynik: wiadomo, które timeouty były za niskim limitem.\nHerdr: w5Q:p4N")
    #expect(HandOver.read("Plan: coś\nUstalenie: x") == nil)
    #expect(HandOver.paths(in: "research context/changes/t/research.md (main ebcae67), 3 z 4") == ["context/changes/t/research.md"])
    // The latest line wins: an older Zrobione stays in the notes.
    #expect(HandOver.read("Zrobione: stare\nZrobione: nowe")?.done == "nowe")
}
