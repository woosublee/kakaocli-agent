import Foundation

/// A KakaoTalk message.
public struct Message: Sendable {
    public let id: Int64
    public let chatId: Int64
    public let senderId: Int64
    public let senderName: String?
    /// Nil for deleted messages unless the caller asked for them explicitly.
    public let text: String?
    public let type: MessageType
    /// Raw type code as stored by KakaoTalk, including the deleted flag.
    public let typeCode: Int
    public let isDeleted: Bool
    public let createdAt: Date
    public let isFromMe: Bool
    /// Quoted text when this message is a reply.
    public let replyTo: String?
    public let fileName: String?

    public enum MessageType: String, Sendable {
        case system, text, photo, video, contact, voice, emoticon, file, reply, photos, card, unknown

        /// KakaoTalk sets this bit on the type code of a deleted message.
        public static let deletedFlag = 16384

        public init(code: Int) {
            switch code & ~Self.deletedFlag {
            case 0: self = .system
            case 1: self = .text
            case 2: self = .photo
            case 3: self = .video
            case 4: self = .contact
            case 5: self = .voice
            case 6, 12, 20, 25: self = .emoticon
            case 18: self = .file
            case 26: self = .reply
            case 27: self = .photos
            case 71: self = .card
            default: self = .unknown
            }
        }
    }
}

/// Conditions for reading messages. All conditions are combined with AND; keywords with OR.
public struct MessageFilter: Sendable {
    public var chatId: Int64?
    public var since: Date?
    public var until: Date?
    public var keywords: [String] = []
    /// Only messages older than this message ID (for paging back).
    public var beforeMessageId: Int64?
    public var excludeChannels = false
    public var includeDeleted = false
    public var limit = 50

    public init() {}
}
