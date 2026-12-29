import ArgumentParser
import Foundation
import KakaoCore

/// Who receives a message. Exactly one option must be given.
struct TargetOptions: ParsableArguments {
    @Option(name: .long, help: "Chat ID (see 'chats')")
    var chatId: Int64?

    @Option(name: .long, help: "Chat name; fails with a list of IDs if it matches more than one chat")
    var chat: String?

    @Flag(name: .customLong("me"), help: "My own chat (나와의 채팅)")
    var selfChat = false

    func validate() throws {
        guard [chatId != nil, chat != nil, selfChat].filter({ $0 }).count == 1 else {
            throw ValidationError("Give exactly one of --chat-id, --chat or --me.")
        }
    }

    func resolve(_ reader: DatabaseReader) throws -> Chat {
        let chats = try reader.chats(limit: nil)
        if let chat { return try ChatMatcher.resolve(chat, in: chats) }
        guard let found = chats.first(where: { selfChat ? $0.type == .selfChat : $0.id == chatId }) else {
            throw ChatLookupError.notFound(chatId.map(String.init) ?? "나와의 채팅")
        }
        return found
    }
}

func describe(_ chat: Chat) -> String {
    "To: \(chat.displayName) [\(chat.type.rawValue), \(chat.memberCount) members, ID \(chat.id)]"
}

func validateMessage(_ message: String) throws {
    guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw ValidationError("The message is empty.")
    }
}
