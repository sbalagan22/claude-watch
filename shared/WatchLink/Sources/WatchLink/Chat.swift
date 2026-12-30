import Foundation

/// One entry of a chat, in the order of the transcript.
public struct ChatItem: Codable, Equatable, Identifiable, Sendable {
    public enum Author: String, Codable, Sendable {
        /// Typed at the Mac.
        case you
        /// Came in through the session's inbox: from this phone or another session.
        case inbox
    }
    public struct Tool: Codable, Equatable, Sendable {
        public var name: String
        /// What it is about, in one line.
        public var title: String
        public var input: String
        public init(name: String, title: String, input: String) { self.name = name; self.title = title; self.input = input }
    }
    public enum Content: Codable, Equatable, Sendable {
        case user(String, Author)
        case claude(String)
        /// Its result comes as a `ToolResult` with the same id.
        case tool(Tool)
        /// Something that happened, such as an interruption.
        case note(String)
    }

    public var id: String
    public var date: Date
    public var content: Content

    public init(id: String, date: Date, content: Content) { self.id = id; self.date = date; self.content = content }
}

public struct ToolResult: Codable, Equatable, Identifiable, Sendable {
    /// The tool call's id.
    public var id: String
    public var text: String
    public var isError: Bool
    public init(id: String, text: String, isError: Bool) { self.id = id; self.text = text; self.isError = isError }
}

/// A piece of a chat. Results may belong to calls in another piece.
public struct ChatPage: Codable, Equatable, Sendable {
    public var sessionID: String
    public var items: [ChatItem]
    public var results: [ToolResult]
    /// Where the page before this one ends. nil at the start of the chat.
    public var earlier: UInt64?

    public init(sessionID: String, items: [ChatItem], results: [ToolResult], earlier: UInt64?) {
        self.sessionID = sessionID; self.items = items; self.results = results; self.earlier = earlier
    }
}

/// The chat on the phone, put together from pages and live additions.
public struct ChatLog: Codable, Equatable, Sendable {
    public private(set) var items: [ChatItem] = []
    public private(set) var results: [String: ToolResult] = [:]
    public private(set) var earlier: UInt64?
    private var known: Set<String> = []
    /// Kept from an earlier visit. How it connects to the rest isn't known, so
    /// it is only shown until the real page arrives.
    private var isExcerpt = false

    public init() {}

    /// The latest page, after opening the chat or connecting again. What was
    /// loaded before stays if the two overlap; otherwise there would be a gap.
    public mutating func open(_ page: ChatPage) {
        let overlaps = !isExcerpt && page.items.contains { known.contains($0.id) }
        if !overlaps { self = ChatLog(); earlier = page.earlier }
        append(page)
    }

    public mutating func append(_ page: ChatPage) {
        for item in page.items where known.insert(item.id).inserted { items.append(item) }
        add(page.results)
    }

    public mutating func prepend(_ page: ChatPage) {
        items.insert(contentsOf: page.items.filter { known.insert($0.id).inserted }, at: 0)
        earlier = page.earlier
        add(page.results)
    }

    private mutating func add(_ new: [ToolResult]) {
        for result in new { results[result.id] = result }
    }

    /// The last part only, for keeping on the phone.
    public func recent(_ count: Int) -> ChatLog {
        var copy = ChatLog()
        copy.items = Array(items.suffix(count))
        copy.known = Set(copy.items.map(\.id))
        copy.results = results.filter { copy.known.contains($0.key) }
        copy.isExcerpt = true
        return copy
    }
}
