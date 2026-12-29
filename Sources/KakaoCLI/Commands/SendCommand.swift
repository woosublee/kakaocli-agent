import ArgumentParser
import Foundation
import KakaoCore

struct SendCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "send",
        abstract: "Send a message and confirm it in the database",
        discussion: "Never retries. Exit code 2 means the result is unknown: check KakaoTalk first."
    )

    @Argument(help: "Message text to send")
    var message: String

    @OptionGroup var target: TargetOptions

    @Flag(name: .long, help: "Only check which chat would receive the message; opens and sends nothing")
    var dryRun = false

    @Flag(name: .long, help: "Open and check the chat window, but type and send nothing")
    var rehearse = false

    func validate() throws {
        try validateMessage(message)
    }

    func run() throws {
        let reader = try openDatabase(dbPath: nil, key: nil)
        defer { reader.close() }
        let target = try target.resolve(reader)
        print(describe(target))
        if dryRun {
            try KakaoAutomator(reader: reader).locate(target.id)
            print("DRY RUN: the chat was found in the chat list. Nothing was opened or sent.")
            return
        }
        do {
            let id = try KakaoAutomator(reader: reader).send(message, to: target.id, rehearse: rehearse)
            print(id.map { "Sent and confirmed (message ID \($0))." } ?? "REHEARSAL: the chat was verified; nothing was typed.")
        } catch AutomationError.unconfirmed {
            fputs("Error: \(AutomationError.unconfirmed)\n", stderr)
            throw ExitCode(2)
        }
    }
}
