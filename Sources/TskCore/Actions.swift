import Foundation

public enum TaskAction: String, CaseIterable, Sendable, Identifiable {
    case agree, reply, accept, sendBack, toDo, archive
    public var id: Self { self }
    public var title: String {
        switch self {
        case .agree: L("Agree", pl: "Zgoda")
        case .reply: L("Reply", pl: "Odpowiedz")
        case .accept: L("Accept", pl: "Akceptuj")
        case .sendBack: L("Send back with notes", pl: "Odeślij z uwagami")
        case .toDo: L("To do", pl: "Do zrobienia")
        case .archive: L("Archive", pl: "Archiwizuj")
        }
    }
    public var requiresReply: Bool { self == .reply || self == .sendBack }
    /// Agree and accept carry an optional comment: text typed in the field goes to the notes too, never lost.
    public func appendsReply(_ reply: String) -> Bool {
        requiresReply || (notifiesAgent && !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    /// Archive keeps the status, so it has no target status.
    public var targetStatus: WritableStatus? {
        switch self {
        case .accept: .done
        case .archive: nil
        default: .ready
        }
    }
    /// Answers to an agent's question or hand-over; an open task has no agent and closing tells nobody.
    public var notifiesAgent: Bool { self != .toDo && self != .archive }
    /// Actions that end the task's life on the board ask "sure?" first.
    public var needsSecondClick: Bool { self == .accept || self == .archive }
    public static func available(for status: TskStatus) -> [TaskAction] {
        switch status {
        case .blocked: [.agree, .reply, .archive]
        case .review: [.accept, .sendBack, .archive]
        case .open: [.toDo, .archive]
        case .ready, .started: [.archive]
        default: []
        }
    }
}

public enum ReplyNotes {
    /// Original notes are preserved byte-for-byte; only the new reply is normalized.
    public static func appending(_ reply: String, to notes: String, language: Language = .current) throws -> String {
        let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TskError.emptyReply }
        let line = language.replyPrefix + " " + trimmed.components(separatedBy: .newlines).joined(separator: " ")
        return notes + (notes.isEmpty || notes.hasSuffix("\n") ? "" : "\n") + line
    }
}

/// Opaque continuation issued only after a reply was confirmed saved. Retry never edits notes.
/// It carries the action, so a completed retry tells the agent the same as the first attempt would have.
public struct StatusRetry: Equatable, Sendable {
    public let expectedTask: TskTask
    public let targetStatus: WritableStatus
    public let action: TaskAction
    fileprivate init(expectedTask: TskTask, targetStatus: WritableStatus, action: TaskAction) {
        self.expectedTask = expectedTask; self.targetStatus = targetStatus; self.action = action
    }
}

public enum ActionOutcome: Equatable, Sendable {
    case completed
    case needsConfirmation
    case notWritten
    case replySavedStatusUnchanged
    case unverified
    case failed
    case busy
}

/// Keep the draft until completed; replace the displayed task whenever `task` is nonnil.
/// On needsConfirmation the caller must explicitly confirm again using the fresh full task.
/// If `retry` is present, confirmation MUST call retryStatus, not perform: the reply is already saved.
public struct ActionResult: Equatable, Sendable {
    public let outcome: ActionOutcome
    public let task: TskTask?
    public let retry: StatusRetry?
    public let message: String
    public let mutation: MutationResult?
}

/// Serializes mutations within this service, including across async suspension points.
/// This reduces races, not eliminates them: tsk has no compare-and-swap between read and write.
public actor TaskActionService {
    private let client: TskClient
    private var running = false
    public init(client: TskClient) { self.client = client }

    public func perform(_ action: TaskAction, on baseline: TskTask, reply: String = "") async -> ActionResult {
        guard !running else { return result(.busy, task: nil, message: busy) }
        running = true
        defer { running = false }
        guard TaskAction.available(for: baseline.status).contains(action) else {
            return result(.failed, task: baseline, message: TskError.invalidAction.localizedDescription)
        }
        var latest: TskTask? = baseline
        var mutated = false
        do {
            let appends = action.appendsReply(reply)
            // The agent asked in tsk's own fields: the answer goes there too, the notes stay as they are.
            if appends && baseline.answersNatively {
                let fresh = try await current(baseline.id)
                latest = fresh
                guard matches(fresh, baseline) else { return conflict(fresh) }
                guard let target = action.targetStatus else { return await archive(expected: fresh) }
                let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw TskError.emptyReply }
                let sent = try await client.reply(baseline.id, text: text)
                switch sent {
                case .acknowledged, .indeterminate:
                    mutated = true
                    let confirmed = try await current(baseline.id)
                    latest = confirmed
                    guard confirmed.nativeReplies > fresh.nativeReplies else {
                        return confirmed.status == fresh.status && sameNotes(confirmed.notes, fresh.notes)
                            ? result(.notWritten, task: confirmed, message: L("The reply was not saved. The text stays in the field.", pl: "Odpowiedź nie została zapisana. Tekst pozostaje w polu."), mutation: sent)
                            : conflict(confirmed, mutation: sent)
                    }
                    guard confirmed.status == baseline.status else { return conflict(confirmed, mutation: sent) }
                    let retry = StatusRetry(expectedTask: confirmed, targetStatus: target, action: action)
                    return await changeStatus(expected: confirmed, target: target, retry: retry)
                default:
                    return result(.notWritten, task: fresh, message: sent.message ?? L("The reply was not saved.", pl: "Odpowiedź nie została zapisana."), mutation: sent)
                }
            }
            let expectedNotes = appends ? try ReplyNotes.appending(reply, to: baseline.notes) : baseline.notes
            let fresh = try await current(baseline.id)
            latest = fresh
            guard matches(fresh, baseline) else { return conflict(fresh) }
            guard let target = action.targetStatus else { return await archive(expected: fresh) }
            if appends {
                let edit = try await client.editNotes(baseline.id, notes: expectedNotes)
                switch edit {
                case .acknowledged, .indeterminate:
                    mutated = true
                    let confirmed = try await current(baseline.id)
                    latest = confirmed
                    if !sameNotes(confirmed.notes, expectedNotes) {
                        if sameNotes(confirmed.notes, baseline.notes) {
                            return result(.notWritten, task: confirmed, message: L("The reply was not saved. The text stays in the field.", pl: "Odpowiedź nie została zapisana. Tekst pozostaje w polu."), mutation: edit)
                        }
                        return conflict(confirmed, mutation: edit)
                    }
                    // An external status change after edit must not be overwritten.
                    guard confirmed.status == baseline.status else { return conflict(confirmed, mutation: edit) }
                    let retry = StatusRetry(expectedTask: confirmed, targetStatus: target, action: action)
                    return await changeStatus(expected: confirmed, target: target, retry: retry)
                default:
                    return result(.notWritten, task: fresh, message: edit.message ?? L("The reply was not saved.", pl: "Odpowiedź nie została zapisana."), mutation: edit)
                }
            }
            return await changeStatus(expected: fresh, target: target, retry: nil)
        } catch {
            return result(mutated ? .unverified : .failed, task: latest,
                          message: mutated ? L("Could not confirm the save. Refresh the task; do not resend the reply blindly.", pl: "Nie udało się potwierdzić zapisu. Odśwież zadanie; nie ponawiaj odpowiedzi w ciemno.") + " \(error.localizedDescription)" : error.localizedDescription)
        }
    }

    /// Marks one check of the open review round; the fresh task comes back either way.
    public func setCheck(_ number: Int, to state: String, on baseline: TskTask) async -> ActionResult {
        guard !running else { return result(.busy, task: nil, message: busy) }
        running = true
        defer { running = false }
        do {
            let fresh = try await current(baseline.id)
            guard fresh.status == .review, let checks = fresh.review?.checks, checks.indices.contains(number - 1),
                  checks[number - 1].text == baseline.review?.checks[safe: number - 1]?.text else { return conflict(fresh) }
            let mutation = try await client.setCheck(baseline.id, number: number, state: state)
            let confirmed = try await current(baseline.id)
            let ok = confirmed.review?.checks[safe: number - 1]?.state == state
            return result(ok ? .completed : .notWritten, task: confirmed,
                          message: ok ? L("Saved.", pl: "Zapisano.") : (mutation.message ?? L("The check was not saved.", pl: "Nie zapisano punktu.")), mutation: mutation)
        } catch {
            return result(.failed, task: baseline, message: error.localizedDescription)
        }
    }

    public func retryStatus(_ retry: StatusRetry) async -> ActionResult {
        guard !running else { return result(.busy, task: nil, message: busy) }
        running = true
        defer { running = false }
        return await changeStatus(expected: retry.expectedTask, target: retry.targetStatus, retry: retry)
    }

    private func changeStatus(expected: TskTask, target: WritableStatus, retry: StatusRetry?) async -> ActionResult {
        var latest = expected
        var attempted = false
        do {
            let fresh = try await current(expected.id)
            latest = fresh
            guard matches(fresh, expected) else { return conflict(fresh, retry: retry) }
            let mutation = try await client.setStatus(expected.id, status: target)
            attempted = true
            switch mutation {
            case .acknowledged, .indeterminate:
                let confirmed = try await current(expected.id)
                latest = confirmed
                if confirmed.status.rawValue == target.rawValue {
                    return result(.completed, task: confirmed, message: L("Saved.", pl: "Zapisano."), mutation: mutation)
                }
                guard confirmed.status == expected.status && sameNotes(confirmed.notes, expected.notes) else {
                    return conflict(confirmed, retry: retry, mutation: mutation)
                }
                return unchanged(confirmed, retry: retry, mutation: mutation)
            default:
                return unchanged(fresh, retry: retry, mutation: mutation)
            }
        } catch {
            if attempted {
                return result(.unverified, task: latest, message: L("Could not confirm the status. Refresh the task before the next action.", pl: "Nie udało się potwierdzić statusu. Odśwież zadanie przed kolejną akcją.") + " \(error.localizedDescription)")
            }
            return result(retry == nil ? .failed : .replySavedStatusUnchanged, task: latest, retry: retry,
                          message: retry == nil ? error.localizedDescription : replySavedStatusUnchanged + ". \(error.localizedDescription)")
        }
    }

    /// Archiving keeps status and notes, so it cannot overwrite an agent's change made after the fresh read.
    /// A direct lookup still finds archived tasks; only the archived list proves the archive.
    /// `tsk archive` is idempotent, so an unconfirmed archive is safe to repeat and needs no inspection.
    private func archive(expected: TskTask) async -> ActionResult {
        var attempted = false
        do {
            let mutation = try await client.archive(expected.id)
            attempted = true
            switch mutation {
            case .acknowledged, .indeterminate:
                if try await client.isArchived(expected.id) {
                    return result(.completed, task: expected, message: L("Archived.", pl: "Zarchiwizowano."), mutation: mutation)
                }
                // Nothing was archived, so the fresh state needs a plain confirmation, not an inspection.
                let confirmed = try await current(expected.id)
                guard matches(confirmed, expected) else { return conflict(confirmed) }
                return result(.notWritten, task: confirmed, message: mutation.message ?? notArchived, mutation: mutation)
            default:
                return result(.notWritten, task: expected, message: mutation.message ?? notArchived, mutation: mutation)
            }
        } catch {
            return result(.failed, task: expected, message: attempted
                ? L("Could not confirm the archive. Refresh the list; archiving again is safe.", pl: "Nie udało się potwierdzić archiwizacji. Odśwież listę; ponowna archiwizacja jest bezpieczna.") + " \(error.localizedDescription)"
                : error.localizedDescription)
        }
    }
    private var notArchived: String { L("The task was not archived.", pl: "Zadanie nie zostało zarchiwizowane.") }

    private func unchanged(_ task: TskTask, retry: StatusRetry?, mutation: MutationResult) -> ActionResult {
        result(retry == nil ? .notWritten : .replySavedStatusUnchanged, task: task, retry: retry,
               message: retry == nil ? (mutation.message ?? L("Status unchanged.", pl: "Status bez zmian.")) : replySavedStatusUnchanged, mutation: mutation)
    }
    private var busy: String { L("The task is being saved.", pl: "Trwa zapisywanie zadania.") }
    private var replySavedStatusUnchanged: String { L("Reply saved, status unchanged", pl: "Odpowiedź zapisana, status bez zmian") }
    private func current(_ id: String) async throws -> TskTask {
        if let task = try await client.fetch(id) { return task }
        if let task = try await client.fetch(id, includeDone: true) { return task }
        throw TskError.taskMissing(id)
    }
    private func matches(_ lhs: TskTask, _ rhs: TskTask) -> Bool {
        lhs.status == rhs.status && sameNotes(lhs.notes, rhs.notes) && lhs.nativeReplies == rhs.nativeReplies
    }
    private func sameNotes(_ lhs: String, _ rhs: String) -> Bool { lhs.utf8.elementsEqual(rhs.utf8) }
    private func conflict(_ task: TskTask, retry: StatusRetry? = nil, mutation: MutationResult? = nil) -> ActionResult {
        // A fresh notes baseline is usable only after explicit confirmation, and only while
        // the original action's source status still holds. It never appends a second reply.
        let continuation = retry.flatMap {
            task.status == $0.expectedTask.status ? StatusRetry(expectedTask: task, targetStatus: $0.targetStatus, action: $0.action) : nil
        }
        return result(.needsConfirmation, task: task, retry: continuation,
                      message: L("The task changed. Check the fresh state and confirm again. Your text was kept.", pl: "Zadanie zmieniło się. Sprawdź świeży stan i potwierdź ponownie. Wpisany tekst został zachowany."), mutation: mutation)
    }
    private func result(_ outcome: ActionOutcome, task: TskTask?, retry: StatusRetry? = nil, message: String, mutation: MutationResult? = nil) -> ActionResult {
        ActionResult(outcome: outcome, task: task, retry: retry, message: message, mutation: mutation)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
