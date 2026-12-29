import Foundation

/// What the database knows about a room, used to tell which on-screen room it is.
public struct ChatLabel: Sendable {
    public let chatId: Int64
    public let type: Chat.ChatType
    /// Stored name, or nil when KakaoTalk shows the member names instead.
    public let name: String?
    public let memberNames: [String]

    public init(chatId: Int64, type: Chat.ChatType, name: String?, memberNames: [String]) {
        self.chatId = chatId; self.type = type; self.name = name; self.memberNames = memberNames
    }

    /// Whether KakaoTalk would show this room under the given title. Member order may differ.
    public func matches(title: String) -> Bool {
        let title = Self.normalize(title)
        guard !title.isEmpty else { return false }
        if let name { return Self.normalize(name) == title }
        guard !memberNames.isEmpty else { return false }
        return Self.parts(memberNames.joined(separator: ", ")) == Self.parts(title)
    }

    private static func parts(_ text: String) -> [String] {
        normalize(text).components(separatedBy: ",").map(normalize).sorted()
    }

    static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }
}

public enum SendTarget {
    /// The title identifies the chat only when no other room could carry it.
    public static func identifies(_ title: String, chatId: Int64, among labels: [ChatLabel]) -> Bool {
        labels.filter { $0.matches(title: title) }.map(\.chatId) == [chatId]
    }

    /// Tell rooms with the same title apart by the last message shown in the chat list.
    /// Exactly one row must show the target's newest text, and no same-titled room may share it.
    public static func pickRow(previews: [String], newest: String?, sameTitleNewest: [String?]) -> Int? {
        guard let newest, !comparable(newest).isEmpty,
              !sameTitleNewest.contains(where: { $0.map { oneLine($0) == oneLine(newest) } ?? false }) else { return nil }
        let hits = previews.indices.filter { shows(previews[$0], newest) }
        return hits.count == 1 ? hits[0] : nil
    }

    private static func shows(_ preview: String, _ message: String) -> Bool {
        let preview = oneLine(preview), message = oneLine(message)
        if preview == message { return true }
        // Long messages are cut off; a short beginning would prove too little.
        let cut = preview.hasSuffix("…") ? String(preview.dropLast()) : preview
        return cut.count >= 20 && message.hasPrefix(cut)
    }

    private static func oneLine(_ text: String) -> String {
        comparable(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The window shows the chat when every recent text from the database is visible in it.
    /// With nothing to compare, the answer is no.
    public static func windowShows(_ recentTexts: [String], visible: [String]) -> Bool {
        let shown = visible.map(comparable)
        return !recentTexts.isEmpty && recentTexts.allSatisfy { text in
            let wanted = comparable(text)
            // KakaoTalk cuts long messages off, so compare the beginning.
            return shown.contains { $0 == wanted || (wanted.count > 80 && $0.hasPrefix(wanted.prefix(80))) }
        }
    }

    /// Row indexes ordered by distance from the expected position.
    public static func searchOrder(count: Int, from start: Int) -> [Int] {
        guard count > 0 else { return [] }
        let start = min(max(start, 0), count - 1)
        return (0..<count).sorted { (abs($0 - start), $0) < (abs($1 - start), $1) }
    }

    static func comparable(_ text: String) -> String {
        ChatLabel.normalize(text).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
}
