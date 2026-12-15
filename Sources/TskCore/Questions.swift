import Foundation

/// One option of an agent's question: `- Label (Recommended): what happens`.
public struct QuestionOption: Equatable, Sendable, Identifiable {
    public let id: Int
    public let label: String
    public let detail: String
    public let recommended: Bool
}

/// A question an agent wrote into the notes: an optional `**Header:**`, the question and at least two options.
public struct AgentQuestion: Equatable, Sendable, Identifiable {
    public let id: Int
    public let header: String?
    public let text: String
    public let options: [QuestionOption]
    /// Several options marked as recommended means "pick any of them".
    public var multiple: Bool { options.filter(\.recommended).count > 1 }
    public var recommendedIDs: Set<Int> { Set(options.filter(\.recommended).map(\.id)) }
}

/// The questions found in the notes and every line that is not part of them.
public struct ParsedNotes: Equatable, Sendable {
    public let questions: [AgentQuestion]
    /// Notes with the question blocks taken out; the rest is shown as ordinary text.
    public let rest: String
    public init(questions: [AgentQuestion], rest: String) { self.questions = questions; self.rest = rest }
}

/// Agents write questions in a fixed shape, but that is a convention, not a guarantee:
/// anything the parser does not recognise stays as note text and the free-text reply stays available.
public enum QuestionParser {
    static let recommendedMarks = ["(Recommended)", "(Rekomendowane)", "(Rekomendacja)", "(Polecane)", "(rekomendowane)", "(recommended)"]
    static let recommendationPrefixes = ["Rekomendacja:", "Recommendation:", "Rekomenduję:"]

    public static func parse(_ notes: String) -> ParsedNotes {
        let lines = notes.components(separatedBy: .newlines)
        var questions: [AgentQuestion] = []
        var consumed = Set<Int>()
        var index = 0
        while index < lines.count {
            guard isOption(lines[index]) else { index += 1; continue }
            var end = index
            while end < lines.count, isOption(lines[end]) { end += 1 }
            let optionLines = Array(lines[index..<end])
            guard optionLines.count >= 2,
                  let questionLine = (0..<index).reversed().first(where: { !trim(lines[$0]).isEmpty && !consumed.contains($0) }),
                  !isOption(lines[questionLine]),
                  let (header, text) = question(trim(lines[questionLine])) else {
                index = end; continue
            }
            var options = optionLines.enumerated().map { option($1, id: $0) }
            var used: Set<Int> = Set(index..<end).union([questionLine])
            // `Rekomendacja: X` right after the options marks X when no option carries the mark itself.
            if end < lines.count, let named = recommendation(trim(lines[end])) {
                used.insert(end)
                if !options.contains(where: \.recommended),
                   let match = options.firstIndex(where: { matches($0.label, named) }) {
                    let o = options[match]
                    options[match] = QuestionOption(id: o.id, label: o.label, detail: o.detail, recommended: true)
                }
            }
            questions.append(AgentQuestion(id: questions.count, header: header, text: text, options: options))
            consumed.formUnion(used)
            index = end
        }
        let rest = lines.enumerated().filter { !consumed.contains($0.offset) }.map(\.element)
            .joined(separator: "\n").trimmingCharacters(in: .newlines)
        return ParsedNotes(questions: questions, rest: rest)
    }

    /// The question of a block written in tsk's own fields (`--why`, `--option`): nil without options.
    public static func native(_ block: TskBlock) -> AgentQuestion? {
        guard !block.options.isEmpty else { return nil }
        let text = [block.why, block.needs].compactMap { $0.flatMap { trim($0).isEmpty ? nil : trim($0) } }.joined(separator: " — ")
        let options = block.options.enumerated().map { option("- " + $0.element, id: $0.offset) }
        return AgentQuestion(id: 0, header: nil, text: text.isEmpty ? L("Pick an answer", pl: "Wybierz odpowiedź") : text, options: options)
    }

    /// The reply line: one answer per question, headed by the question's header when there are several.
    public static func reply(_ questions: [AgentQuestion], picks: [Int: Set<Int>], comment: String = "") -> String? {
        var parts: [String] = []
        for q in questions {
            let chosen = q.options.filter { picks[q.id]?.contains($0.id) ?? false }.map(\.label)
            guard !chosen.isEmpty else { return nil }
            let answer = chosen.joined(separator: " + ")
            let head = q.header ?? (questions.count > 1 ? "\(q.id + 1)" : nil)
            parts.append(head.map { "\($0): \(answer)" } ?? answer)
        }
        let note = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        return parts.joined(separator: "; ") + (note.isEmpty ? "" : " — " + note)
    }

    static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }

    static func isOption(_ line: String) -> Bool {
        let t = trim(line)
        return (t.hasPrefix("- ") || t.hasPrefix("* ")) && t.count > 2
    }

    static func question(_ line: String) -> (String?, String)? {
        if let match = line.range(of: #"^\*\*(.+?):?\*\*:?\s*"#, options: .regularExpression) {
            let header = String(line[match]).replacingOccurrences(of: "*", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: ": "))
            let text = String(line[match.upperBound...])
            return text.isEmpty ? (nil, header) : (header, text)
        }
        // A heading or a note line ending with a colon introduces a plain list, not a question.
        guard !line.hasPrefix("#"), !line.hasSuffix(":") || line.contains("?") else { return nil }
        return (nil, line)
    }

    static func option(_ line: String, id: Int) -> QuestionOption {
        var body = String(trim(line).dropFirst(2))
        var recommended = false
        for mark in recommendedMarks where body.contains(mark) {
            recommended = true
            body = body.replacingOccurrences(of: " " + mark, with: "").replacingOccurrences(of: mark, with: "")
        }
        let (label, detail) = split(body)
        return QuestionOption(id: id, label: label, detail: detail, recommended: recommended)
    }

    /// The label ends at the first ": ", except after a one- or two-character tag,
    /// so "A: hasło + wtyczka: Po lewej…" keeps "A: hasło + wtyczka" as the label.
    static func split(_ body: String) -> (String, String) {
        var search = body.startIndex
        while let colon = body.range(of: ": ", range: search..<body.endIndex) {
            let label = trim(String(body[..<colon.lowerBound]))
            if label.count > 2 {
                return label.count <= 90 ? (label, trim(String(body[colon.upperBound...]))) : (trim(body), "")
            }
            search = colon.upperBound
        }
        return (trim(body), "")
    }

    static func recommendation(_ line: String) -> String? {
        for prefix in recommendationPrefixes where line.hasPrefix(prefix) {
            return trim(String(line.dropFirst(prefix.count)))
        }
        return nil
    }

    static func matches(_ label: String, _ named: String) -> Bool {
        let clean = { (s: String) in s.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .")) }
        let a = clean(label), b = clean(named)
        return !b.isEmpty && (a == b || a.hasPrefix(b) || b.hasPrefix(a))
    }
}

/// Where a question comes from and whether anyone is still waiting for the answer, read from the notes.
public struct NoteContext: Equatable, Sendable {
    /// The agent asked in a conversation and the user did not answer there (`Pytanie z rozmowy bez odpowiedzi przez 60 s`).
    public var fromConversation = false
    /// The session runs outside Herdr, so a reply from here never reaches it on its own.
    public var outsideHerdr = false
    /// `claude --resume …` and the folder to run it in, when the agent left one.
    public var resumeCommand: String?
    public var resumeFolder: String?
    /// The agent's last `Założenie:` line: what it did while waiting.
    public var assumption: String?
    /// `Cel: „…”`, the user's own words the work started from.
    public var goal: String?
    /// `Od: …`, who handed the task over.
    public var from: String?
    /// The pane in the last `Herdr:` signature.
    public var pane: String?

    public static func read(_ notes: String) -> NoteContext {
        var context = NoteContext()
        for raw in notes.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Pytanie z rozmowy") || line.hasPrefix("Question from a conversation") { context.fromConversation = true }
            if line.contains("poza Herdrem") || line.contains("outside Herdr") { context.outsideHerdr = true }
            if let resume = line.range(of: #"`claude --resume [0-9a-f-]+`"#, options: .regularExpression) {
                context.resumeCommand = String(line[resume]).replacingOccurrences(of: "`", with: "")
                if let folder = line[resume.upperBound...].range(of: #"`(/[^`]+)`"#, options: .regularExpression) {
                    context.resumeFolder = String(line[folder]).replacingOccurrences(of: "`", with: "")
                }
            }
            for (prefix, key) in [("Założenie:", \NoteContext.assumption), ("Assumption:", \NoteContext.assumption),
                                  ("Cel:", \NoteContext.goal), ("Goal:", \NoteContext.goal),
                                  ("Od:", \NoteContext.from), ("From:", \NoteContext.from)] where line.hasPrefix(prefix) {
                let value = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { context[keyPath: key] = value }
            }
        }
        context.pane = AgentSender.pane(in: notes)
        return context
    }
}

/// Why a waiting task may no longer be worth the user's attention.
public enum TaskHealth: Equatable, Sendable {
    /// The asking session runs outside Herdr: the answer only lands on the board.
    case outsideHerdr
    /// The signed Herdr pane is gone.
    case agentGone
    /// The agent stopped waiting and went on with an assumption.
    case assumed
    /// Nothing changed for a week.
    case stale(days: Int)

    public var label: String {
        switch self {
        case .outsideHerdr: L("outside Herdr", pl: "poza Herdrem")
        case .agentGone: L("agent gone", pl: "agent odszedł")
        case .assumed: L("went on", pl: "poszedł dalej")
        case .stale(let days): L("\(days) d idle", pl: "\(days) dni stoi")
        }
    }

    /// Signals in order of weight; `livePanes` is nil when Herdr could not be asked, so no pane counts as gone.
    public static func signals(notes: String, status: TskStatus, updated: Date?, livePanes: Set<String>?,
                               now: Date = Date()) -> [TaskHealth] {
        guard status.needsAttention else { return [] }
        let context = NoteContext.read(notes)
        var result: [TaskHealth] = []
        if context.outsideHerdr {
            result.append(.outsideHerdr)
        } else if let pane = context.pane, let livePanes, !livePanes.contains(pane) {
            result.append(.agentGone)
        }
        if status == .blocked, context.assumption != nil { result.append(.assumed) }
        if let updated {
            let days = Int(now.timeIntervalSince(updated) / 86_400)
            if days >= 7 { result.append(.stale(days: days)) }
        }
        return result
    }
}

/// What a `review` task hands back: what the user must do now and what was done, from the agents' note lines.
public struct HandOver: Equatable, Sendable {
    /// The last `Czeka:` line (or its variants): the decision or check the agent waits for.
    public let waiting: String?
    /// The last `Zrobione:` line: what was done, where, which commit.
    public let done: String?
    /// Absolute paths named in those two lines, in order, without duplicates.
    public let paths: [String]
    /// Notes without the two lines shown above them.
    public let rest: String
    /// tsk 0.14+ review round: what the user should check (open, passed, failed) and what comes after.
    public var checks: [TskCheck] = []
    public var next: String? = nil

    static let waitingPrefixes = ["Czeka na gracza:", "Czeka na usera:", "Czeka:", "Od ciebie:", "Odpowiedz:", "Waiting:", "Waiting for:"]
    static let donePrefixes = ["Zrobione:", "Done:"]

    /// A review round in tsk's own fields, topped up with `Czeka:` / `Zrobione:` lines from the notes.
    public static func native(_ review: TskReview, notes: String) -> HandOver {
        let legacy = read(notes)
        let done = review.done.flatMap { $0.isEmpty ? nil : $0 } ?? legacy?.done
        var paths: [String] = []
        for text in [legacy?.waiting, done, review.next].compactMap({ $0 }) {
            for path in Self.paths(in: text) where !paths.contains(path) { paths.append(path) }
        }
        var handOver = HandOver(waiting: legacy?.waiting, done: done, paths: paths, rest: legacy?.rest ?? notes)
        handOver.checks = review.checks
        handOver.next = review.next.flatMap { $0.isEmpty ? nil : $0 }
        return handOver
    }

    /// Nil when the notes carry neither line, so the view shows the notes as before.
    public static func read(_ notes: String) -> HandOver? {
        let lines = notes.components(separatedBy: .newlines)
        func last(_ prefixes: [String]) -> (Int, String)? {
            for (i, raw) in lines.enumerated().reversed() {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if let p = prefixes.first(where: { line.hasPrefix($0) }) {
                    let value = line.dropFirst(p.count).trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty { return (i, value) }
                }
            }
            return nil
        }
        let waiting = last(waitingPrefixes), done = last(donePrefixes)
        guard waiting != nil || done != nil else { return nil }
        var paths: [String] = []
        for text in [waiting?.1, done?.1].compactMap({ $0 }) {
            for path in Self.paths(in: text) where !paths.contains(path) { paths.append(path) }
        }
        let used = Set([waiting?.0, done?.0].compactMap { $0 })
        let rest = lines.enumerated().filter { !used.contains($0.offset) }.map(\.element)
            .joined(separator: "\n").trimmingCharacters(in: .newlines)
        return HandOver(waiting: waiting?.1, done: done?.1, paths: paths, rest: rest)
    }

    static func paths(in text: String) -> [String] {
        // Absolute paths, and repo-relative file paths such as context/changes/x/plan.md.
        let pattern = #"(?:~|/(?:Users|private|Volumes|opt|tmp))/[^\s,;()`'"„”]+|(?<![/\w.])[\w.-]+(?:/[\w.-]+)+\.[A-Za-z]{1,5}\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]).trimmingCharacters(in: CharacterSet(charactersIn: ".:")) }
        }
    }
}
