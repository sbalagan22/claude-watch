import Foundation

/// Everything a phone can ask for. This list is the whole of it: there is no
/// message that runs a command or reads a file by name.
public enum LinkRequest: Codable, Equatable, Sendable {
    /// Read a chat. Its latest page and then every addition follow.
    case openChat(sessionID: String)
    case closeChat
    case olderMessages(sessionID: String, before: UInt64)
    case send(OutgoingMessage)
    /// How a message stands, after a dropped connection. Never sends it.
    case check(messageID: UUID)
    /// The full content of a permission request.
    case review(askID: String)
    case answer(PermissionAnswer)
    case answerQuestion(QuestionAnswer)
    case usage(LinkRange)
    case setMacAlerts(LinkMacAlerts)
}

public enum LinkEvent: Codable, Equatable, Sendable {
    case state(LinkState)
    /// The newest page, in answer to `openChat`.
    case chatOpened(ChatPage)
    case chatAdded(ChatPage)
    case olderMessages(ChatPage)
    case delivery(id: UUID, MessageStatus)
    case review(LinkReview)
    case answered(askID: String, AnswerOutcome)
    /// This phone was removed on the Mac. The connection ends here.
    case removed
    /// nil when nothing has been recorded.
    case usage(LinkRange, LinkUsage?)
}

public struct OutgoingMessage: Codable, Equatable, Identifiable, Sendable {
    /// Made once on the phone. The Mac passes each id on at most once.
    public var id: UUID
    public var sessionID: String
    public var text: String
    public init(id: UUID = UUID(), sessionID: String, text: String) { self.id = id; self.sessionID = sessionID; self.text = text }

    public static let longest = 100_000
}

public enum MessageStatus: Codable, Equatable, Sendable {
    /// Handed to the session. It hasn't shown up in the chat.
    case sent
    /// It is in the transcript.
    case received
    /// Handed over, but the session hasn't taken it.
    case held(String)
    case refused(String)
    /// It did not reach the session.
    case failed(String)

    /// Whether sending the same text again could make Claude read it twice.
    public var mayHaveArrived: Bool {
        switch self {
        case .sent, .received, .held: true
        case .refused, .failed: false
        }
    }
}

public struct PermissionAnswer: Codable, Equatable, Sendable {
    public var askID: String
    public var allow: Bool
    /// The phone's owner was just checked with Face ID, Touch ID or the passcode.
    public var wasVerified: Bool
    public init(askID: String, allow: Bool, wasVerified: Bool = false) {
        self.askID = askID; self.allow = allow; self.wasVerified = wasVerified
    }
}

public enum AnswerOutcome: String, Codable, Equatable, Sendable {
    case sent
    /// Risky: the same answer has to come a second time, a moment later.
    case confirm
    /// Risky, and the phone's owner was not checked.
    case needsVerification
    /// The request has to be opened first.
    case needsReview
    /// Already answered, expired or withdrawn.
    case gone
}

public struct QuestionAnswer: Codable, Equatable, Sendable {
    public var questionID: String
    /// Question text to the chosen labels, or the user's own words.
    public var answers: [String: String]
    public init(questionID: String, answers: [String: String]) { self.questionID = questionID; self.answers = answers }
}
