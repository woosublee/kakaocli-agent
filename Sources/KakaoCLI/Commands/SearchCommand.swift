import ArgumentParser
import Foundation
import KakaoCore

struct SearchCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "search",
        abstract: "Search messages"
    )

    @Argument(help: "Keywords; a message matching any of them is returned")
    var keywords: [String]

    @Option(name: .long, help: "Only this chat (name)")
    var chat: String?

    @Option(name: .long, help: "Only this chat (ID)")
    var chatId: Int64?

    @OptionGroup var range: RangeOptions

    @Option(name: .long, help: "Maximum results")
    var limit: Int = 20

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
        filter.keywords = keywords
        filter.chatId = try resolveChatId(reader, name: chat, id: chatId)
        filter.limit = limit
        try range.apply(to: &filter)

        let results = try reader.messages(filter)
        try printMessages(results, reader: reader, json: json, limit: limit)
    }

    func validate() throws {
        guard !keywords.isEmpty, keywords.allSatisfy({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            throw ValidationError("Keywords must not be empty.")
        }
    }
}
