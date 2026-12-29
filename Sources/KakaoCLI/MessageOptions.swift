import ArgumentParser
import Foundation
import KakaoCore

/// Options shared by the commands that read messages.
struct RangeOptions: ParsableArguments {
    @Option(name: .long, help: "From this time: 30m, 24h, 7d, 2w, 2026-12-18 or '2026-12-18 09:00'")
    var since: String?

    @Option(name: .long, help: "Until this time, not included (same formats as --since)")
    var until: String?

    @Option(name: .long, help: "Only messages older than this message ID (for paging back)")
    var before: Int64?

    @Flag(name: .long, help: "Leave out channel (business account) chats")
    var excludeChannels = false

    @Flag(name: .long, help: "Show the text of deleted messages")
    var includeDeleted = false

    func apply(to filter: inout MessageFilter) throws {
        filter.since = try since.map { try parse($0, option: "--since") }
        filter.until = try until.map { try parse($0, option: "--until") }
        filter.beforeMessageId = before
        filter.excludeChannels = excludeChannels
        filter.includeDeleted = includeDeleted
    }

    private func parse(_ value: String, option: String) throws -> Date {
        guard let date = TimeParser.parse(value) else {
            throw ValidationError("Invalid \(option) '\(value)'. Use 30m, 24h, 7d, 2w, 2026-12-18 or '2026-12-18 09:00'.")
        }
        return date
    }
}

func resolveChatId(_ reader: DatabaseReader, name: String?, id: Int64?) throws -> Int64? {
    if let id { return id }
    guard let name else { return nil }
    return try ChatMatcher.resolve(name, in: reader.chats(limit: nil)).id
}

func printMessages(_ messages: [Message], reader: DatabaseReader, json: Bool, limit: Int) throws {
    let names = messages.isEmpty ? [:] : Dictionary(
        try reader.chats(limit: nil).map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })

    if json {
        JSONOutput.printArray(messages.map { msg in
            var dict: [String: Any] = [
                "id": msg.id,
                "chat_id": msg.chatId,
                "sender_id": msg.senderId,
                "type": msg.type.rawValue,
                "type_code": msg.typeCode,
                "timestamp": ISO8601DateFormatter().string(from: msg.createdAt),
                "is_from_me": msg.isFromMe,
            ]
            if let name = names[msg.chatId] { dict["chat"] = name }
            if let name = msg.senderName { dict["sender"] = name }
            if let text = msg.text { dict["text"] = text }
            if let reply = msg.replyTo { dict["reply_to"] = reply }
            if let file = msg.fileName { dict["file_name"] = file }
            if msg.isDeleted { dict["deleted"] = true }
            return dict
        })
    } else if messages.isEmpty {
        print("No messages found.")
    } else {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        for msg in messages.reversed() {
            let sender = msg.isFromMe ? "Me" : (msg.senderName ?? "Unknown")
            var text = msg.text ?? ""
            if let file = msg.fileName { text = "[file] \(file)" }
            if text.isEmpty { text = msg.isDeleted ? "[deleted]" : "[\(msg.type.rawValue)]" }
            if let reply = msg.replyTo { text += "  (re: \(reply.prefix(40)))" }
            print("\(formatter.string(from: msg.createdAt)) [\(names[msg.chatId] ?? String(msg.chatId))] \(sender): \(text)")
        }
    }
    if messages.count == limit, let oldest = messages.last {
        fputs("Limit of \(limit) reached. Older messages: --before \(oldest.id)\n", stderr)
    }
}
