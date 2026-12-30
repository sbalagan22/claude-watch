import Foundation
import Observation
import WatchLink

/// Claude's own questions (AskUserQuestion), kept until they are answered.
///
/// Claude Code lets a hook answer one by returning the chosen answers with the
/// question: code.claude.com/docs/en/hooks. The terminal shows the question at
/// the same time, and the first answer counts. Without an answer from the phone
/// nothing is returned and the terminal stays in charge.
@MainActor
@Observable
final class QuestionCenter {
    private(set) var pending: [LinkQuestion] = []
    @ObservationIgnored private var replies: [String: @MainActor ([String: String]?) -> Bool] = [:]
    @ObservationIgnored private var receivedAt: [String: Date] = [:]
    /// Only while a phone could answer. Otherwise questions pass straight by.
    @ObservationIgnored var isEnabled: @MainActor () -> Bool = { false }

    func add(_ question: LinkQuestion, at now: Date = Date(), reply: @escaping @MainActor ([String: String]?) -> Bool) {
        guard replies[question.id] == nil else { return }
        replies[question.id] = reply
        receivedAt[question.id] = now
        pending.append(question)
    }

    /// False when it was already answered.
    func answer(_ answer: QuestionAnswer) -> Bool {
        guard let question = pending.first(where: { $0.id == answer.questionID }),
              Set(question.items.map(\.text)) == Set(answer.answers.keys),
              answer.answers.values.allSatisfy({ !$0.isEmpty }), let reply = take(question.id) else { return false }
        return reply(answer.answers)
    }

    func withdraw(_ id: String) { _ = take(id)?(nil) }
    func withdrawAll() { pending.map(\.id).forEach(withdraw) }

    /// Answered on the Mac: the session went on.
    func sessionsChanged(_ sessions: [Session]) {
        for question in pending {
            let session = sessions.first { $0.id == question.sessionID }
            if let session, session.state == .needsYou || session.updatedAt <= receivedAt[question.id] ?? .distantPast { continue }
            withdraw(question.id)
        }
    }

    private func take(_ id: String) -> (@MainActor ([String: String]?) -> Bool)? {
        pending.removeAll { $0.id == id }
        receivedAt[id] = nil
        return replies.removeValue(forKey: id)
    }

    nonisolated static let tool = "AskUserQuestion"

    nonisolated static func question(id: String, payload: JSON) -> LinkQuestion? {
        guard payload["tool_name"]?.string == tool, let session = payload["session_id"]?.string,
              let questions = payload["tool_input"]?["questions"]?.array, !questions.isEmpty else { return nil }
        let items = questions.compactMap { question -> LinkQuestion.Item? in
            guard let text = question["question"]?.string else { return nil }
            return .init(text: text, header: question["header"]?.string ?? "",
                         options: (question["options"]?.array ?? []).compactMap { option in
                             option["label"]?.string.map { .init(label: $0, detail: option["description"]?.string ?? "") }
                         },
                         allowsSeveral: question["multiSelect"] == .bool(true))
        }
        // Half a question can't be answered.
        guard items.count == questions.count else { return nil }
        return LinkQuestion(id: id, sessionID: session, items: items, canAnswer: true)
    }
}
