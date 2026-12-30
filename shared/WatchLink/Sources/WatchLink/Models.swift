import Foundation

/// Raise this whenever a message changes in a way the other side can't read.
/// The two apps compare it before anything else is said.
public enum LinkVersion {
    public static let current = 1
}

/// One session, as the phone shows it. Missing figures are nil, never zero.
public struct LinkSession: Codable, Equatable, Identifiable, Sendable {
    /// The icon on the source badge.
    public enum Source: String, Codable, Sendable { case editorExtension, editorTerminal, terminal, desktop, remote }

    public var id: String
    public var name: String
    public var project: String
    public var branch: String
    public var state: SessionState
    /// The state in words, such as "Waiting on 2 tasks".
    public var stateText: String
    public var source: Source
    public var sourceName: String
    /// "Plan", "Auto" and so on.
    public var mode: String?
    public var model: String?
    public var contextPercent: Double?
    public var tokens: Int?
    public var costUSD: Double?
    public var updatedAt: Date
    public var workingSince: Date?
    public var lastTurnDuration: Double?
    public var backgroundTasks: Int
    /// Stopped by a limit that is still in force.
    public var isPaused: Bool
    /// Why it failed.
    public var failure: String?
    /// nil when messages can be sent to it, else why not.
    public var cannotSend: String?

    public init(id: String, name: String, project: String, branch: String = "", state: SessionState, stateText: String,
                source: Source, sourceName: String, mode: String? = nil, model: String? = nil,
                contextPercent: Double? = nil, tokens: Int? = nil, costUSD: Double? = nil, updatedAt: Date,
                workingSince: Date? = nil, lastTurnDuration: Double? = nil, backgroundTasks: Int = 0,
                isPaused: Bool = false, failure: String? = nil, cannotSend: String? = nil) {
        self.id = id; self.name = name; self.project = project; self.branch = branch
        self.state = state; self.stateText = stateText
        self.source = source; self.sourceName = sourceName
        self.mode = mode; self.model = model
        self.contextPercent = contextPercent; self.tokens = tokens; self.costUSD = costUSD
        self.updatedAt = updatedAt; self.workingSince = workingSince
        self.lastTurnDuration = lastTurnDuration; self.backgroundTasks = backgroundTasks
        self.isPaused = isPaused; self.failure = failure; self.cannotSend = cannotSend
    }

    /// Every word has to be somewhere in what the row shows.
    public func matches(_ query: String) -> Bool {
        let text = [name, project, branch, sourceName].joined(separator: " ")
        return query.split(separator: " ").allSatisfy { text.localizedCaseInsensitiveContains($0) }
    }
}

/// A permission request, without its content. `LinkReview` has that.
public struct LinkAsk: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var sessionID: String
    public var title: String
    public var summary: String
    public var receivedAt: Date
    public var isRisky: Bool

    public init(id: String, sessionID: String, title: String, summary: String, receivedAt: Date, isRisky: Bool) {
        self.id = id; self.sessionID = sessionID; self.title = title; self.summary = summary
        self.receivedAt = receivedAt; self.isRisky = isRisky
    }
}

/// The whole request. Nothing in it is cut off.
public struct LinkReview: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case plain, added, removed, note }
    public struct Line: Codable, Equatable, Sendable {
        public var kind: Kind
        public var text: String
        public init(kind: Kind, text: String) { self.kind = kind; self.text = text }
    }
    public struct Warning: Codable, Equatable, Sendable {
        public var title: String
        public var detail: String
        public init(title: String, detail: String) { self.title = title; self.detail = detail }
    }

    public var askID: String
    public var tool: String
    public var folder: String
    public var lines: [Line]
    public var warnings: [Warning]

    public init(askID: String, tool: String, folder: String, lines: [Line], warnings: [Warning]) {
        self.askID = askID; self.tool = tool; self.folder = folder; self.lines = lines; self.warnings = warnings
    }
}

/// Something Claude asks with choices to pick from.
public struct LinkQuestion: Codable, Equatable, Identifiable, Sendable {
    public struct Option: Codable, Equatable, Sendable {
        public var label: String
        public var detail: String
        public init(label: String, detail: String) { self.label = label; self.detail = detail }
    }
    public struct Item: Codable, Equatable, Sendable {
        public var text: String
        public var header: String
        public var options: [Option]
        public var allowsSeveral: Bool
        public init(text: String, header: String, options: [Option], allowsSeveral: Bool) {
            self.text = text; self.header = header; self.options = options; self.allowsSeveral = allowsSeveral
        }
    }

    public var id: String
    public var sessionID: String
    public var items: [Item]
    /// False shows the question with "Answer on your Mac".
    public var canAnswer: Bool

    public init(id: String, sessionID: String, items: [Item], canAnswer: Bool) {
        self.id = id; self.sessionID = sessionID; self.items = items; self.canAnswer = canAnswer
    }
}

public struct LinkLimit: Codable, Equatable, Sendable {
    /// 0 to 100. nil when it isn't known.
    public var usedPercent: Double?
    public var resetsAt: Date?
    /// When this was true.
    public var seenAt: Date?
    public init(usedPercent: Double?, resetsAt: Date?, seenAt: Date?) {
        self.usedPercent = usedPercent; self.resetsAt = resetsAt; self.seenAt = seenAt
    }
}

public struct LinkLimits: Codable, Equatable, Sendable {
    public enum Window: String, Codable, Sendable {
        case fiveHour, weekly
        public var title: String { self == .fiveHour ? "5 hour" : "Weekly" }
    }
    public var fiveHour: LinkLimit?
    public var weekly: LinkLimit?
    /// The one holding Claude back right now.
    public var reached: Window?
    public init(fiveHour: LinkLimit?, weekly: LinkLimit?, reached: Window?) {
        self.fiveHour = fiveHour; self.weekly = weekly; self.reached = reached
    }
}

/// Which alerts the Mac shows. The phone keeps its own choices to itself.
public struct LinkMacAlerts: Codable, Equatable, Sendable {
    public var needsYou: Bool
    public var done: Bool
    public var failed: Bool
    public var limit: Bool
    public init(needsYou: Bool, done: Bool, failed: Bool, limit: Bool) {
        self.needsYou = needsYou; self.done = done; self.failed = failed; self.limit = limit
    }
}

/// Everything the list shows. Sent whole whenever something in it changes.
public struct LinkState: Codable, Equatable, Sendable {
    public var sessions: [LinkSession]
    public var asks: [LinkAsk]
    public var questions: [LinkQuestion]
    public var limits: LinkLimits?
    public var tokensToday: Int?
    public var costToday: Double?
    public var macAlerts: LinkMacAlerts
    /// Why the list can't be trusted, such as missing hooks.
    public var problem: String?

    public init(sessions: [LinkSession], asks: [LinkAsk], questions: [LinkQuestion], limits: LinkLimits?,
                tokensToday: Int?, costToday: Double?, macAlerts: LinkMacAlerts, problem: String? = nil) {
        self.sessions = sessions; self.asks = asks; self.questions = questions; self.limits = limits
        self.tokensToday = tokensToday; self.costToday = costToday; self.macAlerts = macAlerts; self.problem = problem
    }
}

// MARK: - Usage

public enum LinkRange: String, Codable, CaseIterable, Sendable { case day, week, month }

public struct LinkUsage: Codable, Equatable, Sendable {
    public struct Bar: Codable, Equatable, Identifiable, Sendable {
        public var start: Date
        public var tokens: Int
        /// nil when nothing in it has a known price.
        public var costUSD: Double?
        public var id: Date { start }
        public init(start: Date, tokens: Int, costUSD: Double?) { self.start = start; self.tokens = tokens; self.costUSD = costUSD }
    }
    public struct Share: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var name: String
        public var tokens: Int
        public var costUSD: Double?
        public init(id: String, name: String, tokens: Int, costUSD: Double?) {
            self.id = id; self.name = name; self.tokens = tokens; self.costUSD = costUSD
        }
    }
    public var range: LinkRange
    public var tokens: Int
    public var costUSD: Double?
    public var unpricedModels: [String]
    public var change: Double?
    /// Oldest first; the last is the current period.
    public var bars: [Bar]
    /// One per day, oldest first.
    public var days: [Bar]
    public var projects: [Share]
    public var models: [Share]

    public init(range: LinkRange, tokens: Int, costUSD: Double?, unpricedModels: [String], change: Double?,
                bars: [Bar], days: [Bar], projects: [Share], models: [Share]) {
        self.range = range; self.tokens = tokens; self.costUSD = costUSD; self.unpricedModels = unpricedModels
        self.change = change; self.bars = bars; self.days = days; self.projects = projects; self.models = models
    }
}
