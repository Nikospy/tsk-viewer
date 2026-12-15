import Foundation

/// Unknown future statuses remain visible, but never acquire mutation actions.
public enum TskStatus: Hashable, Sendable, Codable {
    case open, ready, started, blocked, review, done
    case unknown(String)

    public init(rawValue: String) {
        switch rawValue {
        case "open": self = .open
        case "ready": self = .ready
        case "started": self = .started
        case "blocked": self = .blocked
        case "review": self = .review
        case "done": self = .done
        default: self = .unknown(rawValue)
        }
    }
    public var rawValue: String {
        switch self {
        case .open: "open"
        case .ready: "ready"
        case .started: "started"
        case .blocked: "blocked"
        case .review: "review"
        case .done: "done"
        case .unknown(let value): value
        }
    }
    public var needsAttention: Bool { self == .blocked || self == .review }
    public init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public struct TskStep: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let done: Bool

    public init(id: String, title: String, done: Bool = false) {
        self.id = id; self.title = title; self.done = done
    }
    private enum CodingKeys: String, CodingKey { case id, shortID = "short_id", title, text, done, completed }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .shortID) ?? c.decodeIfPresent(String.self, forKey: .id) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? c.decodeIfPresent(String.self, forKey: .text) ?? ""
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? c.decodeIfPresent(Bool.self, forKey: .completed) ?? false
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .shortID); try c.encode(title, forKey: .title); try c.encode(done, forKey: .done)
    }
}

/// One reply to a block, or one piece of feedback to a review round (tsk 0.14+).
public struct TskReply: Codable, Equatable, Sendable {
    public let by: String?
    public let text: String
    public init(by: String? = nil, text: String) { self.by = by; self.text = text }
}

/// A block's question in tsk's own fields: `tsk status T blocked --why … --option …`.
public struct TskBlock: Codable, Equatable, Sendable {
    public let why: String?
    public let needs: String?
    public let options: [String]
    /// Who it waits on: "you" (the default), a task such as T202, an agent profile, or other text.
    public let on: String?
    public let replies: [TskReply]
    public init(why: String? = nil, needs: String? = nil, options: [String] = [], on: String? = "you", replies: [TskReply] = []) {
        self.why = why; self.needs = needs; self.options = options; self.on = on; self.replies = replies
    }
    private enum CodingKeys: String, CodingKey { case why, needs, options, on, replies }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        why = try c.decodeIfPresent(String.self, forKey: .why)
        needs = try c.decodeIfPresent(String.self, forKey: .needs)
        options = try c.decodeIfPresent([String].self, forKey: .options) ?? []
        on = try c.decodeIfPresent(String.self, forKey: .on)
        replies = try c.decodeIfPresent([TskReply].self, forKey: .replies) ?? []
    }
    /// Says something the user can answer: a question, a need or options.
    public var asks: Bool { [why, needs].contains { !($0 ?? "").isEmpty } || !options.isEmpty }
}

public struct TskCheck: Codable, Equatable, Sendable {
    public let text: String
    /// open, passed or failed.
    public let state: String
    public init(text: String, state: String = "open") { self.text = text; self.state = state }
}

/// An open review round in tsk's own fields: `tsk status T review --done … --check … --next …`.
public struct TskReview: Codable, Equatable, Sendable {
    public let round: Int?
    public let done: String?
    public let checks: [TskCheck]
    public let next: String?
    public let on: String?
    public let feedback: [TskReply]
    public init(round: Int? = 1, done: String? = nil, checks: [TskCheck] = [], next: String? = nil, on: String? = "you", feedback: [TskReply] = []) {
        self.round = round; self.done = done; self.checks = checks; self.next = next; self.on = on; self.feedback = feedback
    }
    private enum CodingKeys: String, CodingKey { case round, done, checks, next, on, feedback }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        round = try c.decodeIfPresent(Int.self, forKey: .round)
        done = try c.decodeIfPresent(String.self, forKey: .done)
        checks = try c.decodeIfPresent([TskCheck].self, forKey: .checks) ?? []
        next = try c.decodeIfPresent(String.self, forKey: .next)
        on = try c.decodeIfPresent(String.self, forKey: .on)
        feedback = try c.decodeIfPresent([TskReply].self, forKey: .feedback) ?? []
    }
    public var says: Bool { [done, next].contains { !($0 ?? "").isEmpty } || !checks.isEmpty }
}

/// `id` is the user-facing T number. A nil project denotes the desk.
public struct TskTask: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let project: String?
    public let status: TskStatus
    public let notes: String
    public let steps: [TskStep]
    /// tsk 0.14+: the open block and review round, in tsk's own fields (only in `tsk list T --json`).
    public let block: TskBlock?
    public let review: TskReview?
    /// Replies to the open block or review round so far; a native reply is confirmed by this count.
    public var nativeReplies: Int { (block?.replies.count ?? 0) + (review?.feedback.count ?? 0) }
    /// The agent asked in tsk's own fields, so the answer goes there too (`tsk reply`), not into the notes.
    public var answersNatively: Bool {
        switch status {
        case .blocked: block?.asks ?? false
        case .review: review?.says ?? false
        default: false
        }
    }
    /// tsk reports a project as its repository path; people know it by the folder name.
    public var projectName: String { project.map { URL(fileURLWithPath: $0).lastPathComponent } ?? L("Desk", pl: "Biurko") }

    public init(id: String, title: String, project: String? = nil, status: TskStatus, notes: String = "", steps: [TskStep] = [],
                block: TskBlock? = nil, review: TskReview? = nil) {
        self.id = id; self.title = title; self.project = project
        self.status = status; self.notes = notes; self.steps = steps; self.block = block; self.review = review
    }
    private enum CodingKeys: String, CodingKey { case id, shortID = "short_id", number, title, project, status, notes, steps, block, review }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let short = try c.decodeIfPresent(String.self, forKey: .shortID) {
            id = short
        } else if let number = try c.decodeIfPresent(Int.self, forKey: .number) {
            id = "T\(number)"
        } else {
            id = try c.decode(String.self, forKey: .id)
        }
        title = try c.decode(String.self, forKey: .title)
        project = try c.decodeIfPresent(String.self, forKey: .project)
        status = try c.decode(TskStatus.self, forKey: .status)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        steps = try c.decodeIfPresent([TskStep].self, forKey: .steps) ?? []
        // Older tsk has neither; an unreadable shape must not hide the task.
        block = (try? c.decodeIfPresent(TskBlock.self, forKey: .block)) ?? nil
        review = (try? c.decodeIfPresent(TskReview.self, forKey: .review)) ?? nil
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .shortID); try c.encode(title, forKey: .title)
        try c.encodeIfPresent(project, forKey: .project); try c.encode(status, forKey: .status)
        try c.encode(notes, forKey: .notes); try c.encode(steps, forKey: .steps)
        try c.encodeIfPresent(block, forKey: .block); try c.encodeIfPresent(review, forKey: .review)
    }
}

public struct TaskGroup: Identifiable, Equatable, Sendable {
    public let project: String?
    public let tasks: [TskTask]
    public var id: String { project.map { "project:\($0)" } ?? "desk:" }
    public var title: String { project.map { URL(fileURLWithPath: $0).lastPathComponent } ?? L("Desk", pl: "Biurko") }
}

public enum TaskGrouping {
    public static func attentionCount(_ tasks: [TskTask]) -> Int {
        tasks.lazy.filter { $0.status.needsAttention }.count
    }
    /// ⌘F: a topic whose name matches keeps all its tasks; otherwise only tasks whose title or number matches.
    /// Case and Polish diacritics are ignored.
    public static func filter(_ groups: [TaskGroup], query: String) -> [TaskGroup] {
        let words = fold(query).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return groups }
        func hit(_ text: String) -> Bool { let t = fold(text); return words.allSatisfy { t.contains($0) } }
        return groups.compactMap { group in
            if hit(group.title + " " + (group.project ?? "")) { return group }
            let tasks = group.tasks.filter { hit($0.title + " " + $0.id) }
            return tasks.isEmpty ? nil : TaskGroup(project: group.project, tasks: tasks)
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "ł", with: "l")
    }

    public static func groups(_ tasks: [TskTask], includeOtherStatuses: Bool = false) -> [TaskGroup] {
        let filtered = tasks.filter { $0.status != .done && (includeOtherStatuses || $0.status.needsAttention) }
        return Dictionary(grouping: filtered, by: \.project).map { TaskGroup(project: $0.key, tasks: $0.value.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}
