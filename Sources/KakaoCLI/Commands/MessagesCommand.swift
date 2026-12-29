import ArgumentParser
import Foundation
import KakaoCore

struct MessagesCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "messages",
        abstract: "Show recent messages"
    )

    @Option(name: .long, help: "Chat name; fails with a list of IDs if it matches more than one chat")
    var chat: String?

    @Option(name: .long, help: "Filter by chat ID")
    var chatId: Int64?

    @OptionGroup var range: RangeOptions

    @Option(name: .long, help: "Maximum number of messages")
    var limit: Int = 50

    @Flag(name: .long, help: "Output as JSON")
    var json = false

    @Option(name: .long, help: "Path to database file")
    var db: String?

    @Option(name: .long, help: "Database encryption key")
    var key: String?

    func run() throws {
        let reader = try openDatabase(dbPath: db, key: key)
        defer { reader.close() }

        var filter = MessageFilter()
        filter.chatId = try resolveChatId(reader, name: chat, id: chatId)
        filter.limit = limit
        try range.apply(to: &filter)

        let messages = try reader.messages(filter)
        try printMessages(messages, reader: reader, json: json, limit: limit)
    }
}
