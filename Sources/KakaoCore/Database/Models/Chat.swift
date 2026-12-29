import Foundation

/// A KakaoTalk chat room.
public struct Chat: Sendable {
    public let id: Int64
    public let type: ChatType
    public let displayName: String
    public let memberCount: Int
    public let lastMessageId: Int64?
    public let lastMessageAt: Date?
    public let unreadCount: Int

    public enum ChatType: String, Sendable {
        case direct = "direct"
        case group = "group"
        case channel = "channel"
        case openDirect = "open_direct"
        case openChat = "open"
        case selfChat = "self"
        case system = "system"
        case unknown = "unknown"

        public init(code: Int) {
            switch code {
            case 0: self = .direct
            case 1: self = .group
            case 2: self = .channel
            case 3: self = .openDirect
            case 4: self = .openChat
            case 5: self = .selfChat
            case 9999...: self = .system
            default: self = .unknown
            }
        }
    }
}

public enum ChatLookupError: Error, CustomStringConvertible {
    case notFound(String)
    case ambiguous(String, [Chat])

    public var description: String {
        switch self {
        case .notFound(let name):
            return "Chat '\(name)' not found."
        case .ambiguous(let name, let chats):
            let lines = chats.prefix(20).map { "  --chat-id \($0.id)  [\($0.type.rawValue)] \($0.displayName)" }
            let more = chats.count > 20 ? "\n  ... and \(chats.count - 20) more" : ""
            return "'\(name)' matches \(chats.count) chats. Pick one by ID:\n" + lines.joined(separator: "\n") + more
        }
    }
}

public enum ChatMatcher {
    /// A unique exact name wins, then a unique partial match. Anything else is an error.
    public static func resolve(_ name: String, in chats: [Chat]) throws -> Chat {
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { throw ChatLookupError.notFound(name) }
        let exact = chats.filter {
            $0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(wanted) == .orderedSame
        }
        let matches = exact.isEmpty
            ? chats.filter { squeeze($0.displayName).localizedCaseInsensitiveContains(squeeze(wanted)) }
            : exact
        if matches.count == 1 { return matches[0] }
        throw matches.isEmpty ? ChatLookupError.notFound(name) : ChatLookupError.ambiguous(name, matches)
    }

    /// Partial matches ignore spacing, which people rarely type exactly.
    private static func squeeze(_ text: String) -> String {
        text.filter { !$0.isWhitespace }
    }
}
