import ArgumentParser
import Foundation
import KakaoCore

struct ScheduleCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "schedule",
        abstract: "Send a message once at a set time",
        discussion: "A message that cannot go out within 2 minutes of its time (or by --until) is never sent.",
        subcommands: [Add.self, Queue.self, List.self, Cancel.self, Run.self]
    )

    struct Add: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Schedule a message")

        @Argument(help: "Message text to send")
        var message: String

        @Option(name: .long, help: "When: '2026-12-19 09:00', 18:30 (today) or +30m")
        var at: String

        @OptionGroup var target: TargetOptions

        func validate() throws {
            try validateMessage(message)
        }

        func run() throws {
            guard let date = TimeParser.parseFuture(at) else {
                throw ValidationError("--at must be a future time: '2026-12-19 09:00', 18:30 (today) or +30m.")
            }
            let reader = try openDatabase(dbPath: nil, key: nil)
            defer { reader.close() }
            let chat = try target.resolve(reader)
            print(describe(chat))
            try KakaoAutomator(reader: reader).locate(chat.id)
            let item = try ScheduleStore().add(chatId: chat.id, chatName: chat.displayName, text: message, at: date)
            print("Scheduled #\(item.id) for \(timeText(item.at)).")
        }
    }

    /// For scripts: needs no macOS permissions, because `run` does the checks and the sending.
    struct Queue: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Hand a message over to 'run', to go out as soon as possible")

        @Argument(help: "Message text to send")
        var message: String

        @Option(name: .long, help: "Chat ID (see 'chats')")
        var chatId: Int64

        @Option(name: .long, help: "Chat name, for the list and notifications")
        var name: String

        @Option(name: .long, help: "Never send after this time (same formats as 'add --at')")
        var until: String

        @Option(name: .long, help: "Skip if I already sent this chat a message starting with this text today")
        var oncePerDay: String?

        @Flag(name: .long, help: "Open and check the chat, but send nothing")
        var rehearse = false

        func validate() throws {
            try validateMessage(message)
            if let oncePerDay, oncePerDay.isEmpty { throw ValidationError("--once-per-day must not be empty.") }
        }

        func run() throws {
            guard let deadline = TimeParser.parseFuture(until) else {
                throw ValidationError("--until must be a future time.")
            }
            let item = try ScheduleStore().add(chatId: chatId, chatName: name, text: message, at: Date(),
                                               until: deadline, oncePerDay: oncePerDay, rehearse: rehearse ? true : nil)
            print("Queued #\(item.id) until \(timeText(deadline)).")
        }
    }

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show scheduled messages and their results")

        func run() throws {
            let items = try ScheduleStore().load().sorted { $0.at < $1.at }
            if items.isEmpty { print("Nothing scheduled.") }
            for item in items {
                print("#\(item.id) \(timeText(item.at)) [\(item.status.rawValue)] \(item.chatName): \(item.text)"
                    + (item.note.map { "  (\($0))" } ?? ""))
            }
        }
    }

    struct Cancel: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Cancel a message that has not been sent")

        @Argument(help: "Number shown by 'schedule list'")
        var id: Int

        func run() throws {
            guard try ScheduleStore().cancel(id) else {
                print("#\(id) is not waiting to be sent.")
                throw ExitCode.failure
            }
            print("Cancelled #\(id).")
        }
    }

    struct Run: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Send what is due now (called by launchd)")

        func run() throws {
            let store = ScheduleStore()
            do { try relay(store) } catch { print("relay: \(error)") }
            var tried: Set<Int> = []
            while true {
                let (next, missed) = try store.claim(excluding: tried)
                for item in missed {
                    notify("예약 메시지를 보내지 않았습니다", "\(item.chatName): \(item.note ?? "보낼 시각이 지났습니다.")")
                }
                guard let item = next else { return }
                tried.insert(item.id)
                deliver(item, store)
            }
        }

        /// Queue today's posts that ~/.kakaocli/relay.json asks to copy.
        private func relay(_ store: ScheduleStore) throws {
            let now = Date()
            let active = try RelayRule.load().compactMap { rule in rule.window(now: now).map { (rule, $0) } }
            if active.isEmpty { return }
            let day = now.formatted(.iso8601.year().month().day().dateSeparator(.dash).timeSeparator(.omitted))
            let done = Set(try store.load().compactMap(\.origin))
            let open = active.filter { !done.contains("\($0.0.name) \(day)") }
            if open.isEmpty { return }

            let reader = try openDatabase(dbPath: nil, key: nil)
            defer { reader.close() }
            for (rule, window) in open {
                let origin = "\(rule.name) \(day)"
                switch rule.judge(try reader.texts(from: rule.sender, chatId: rule.fromChat, since: window.start)) {
                case .nothing:
                    continue
                case .copy(let text):
                    let firstLink = text.components(separatedBy: rule.linkPrefix)[0] + rule.linkPrefix
                    let item = try store.addOnce(origin, chatId: rule.toChat, chatName: rule.toName, text: text,
                                                 at: now, until: window.end, oncePerDay: firstLink)
                    if let item { print("#\(item.id) relays \(rule.name)") }
                case .unexpected:
                    // Keep looking for a proper list, but say this only once.
                    let noted = try store.addOnce(origin + " unexpected", chatId: rule.toChat, chatName: rule.toName,
                                                  text: rule.name, at: now, until: window.end, status: .skipped)
                    if noted != nil {
                        notify("옮길 글의 모양이 평소와 다릅니다", "\(rule.name): 직접 확인해 주세요.")
                    }
                }
            }
        }

        private func deliver(_ item: ScheduledMessage, _ store: ScheduleStore) {
            do {
                let reader = try openDatabase(dbPath: nil, key: nil)
                defer { reader.close() }
                let rehearse = item.rehearse == true
                let alreadySent = try item.oncePerDay.map {
                    try reader.didSend(prefix: $0, chatId: item.chatId, since: Calendar.current.startOfDay(for: Date()))
                } ?? false
                if alreadySent && !rehearse {
                    try store.finish(item.id, .skipped, note: "already sent today")
                    print("#\(item.id) skipped: already sent today")
                    return
                }
                let automator = try KakaoAutomator(reader: reader)
                if let reason = automator.busyReason() {
                    _ = try store.retryLater(item.id, note: reason, countsAsFailure: false)
                    print("#\(item.id) waiting: \(reason)")
                    return
                }
                let id = try automator.send(item.text, to: item.chatId, rehearse: rehearse)
                if rehearse {
                    try store.finish(item.id, .rehearsed, note: "chat verified, nothing sent; already sent today: \(alreadySent)")
                } else {
                    try? store.finish(item.id, .sent, note: id.map { "message ID \($0)" })
                }
                print("#\(item.id) \(rehearse ? "rehearsed" : "sent")")
            } catch AutomationError.unconfirmed {
                try? store.finish(item.id, .unconfirmed, note: "check KakaoTalk")
                notify("예약 메시지 전송을 확인하지 못했습니다", "\(item.chatName): 카카오톡에서 직접 확인해 주세요.")
            } catch let error as AutomationError {
                // Every other automation error means nothing was sent, so trying again is safe.
                let badTiming: Bool
                switch error {
                // The chat list may be filtered or on another tab while someone uses it.
                case .notReady, .draftPresent, .chatNotFound: badTiming = true
                default: badTiming = false
                }
                let waiting = (try? store.retryLater(item.id, note: "\(error)", countsAsFailure: !badTiming)) ?? false
                print("#\(item.id) \(waiting ? "will try again" : "gave up"): \(error)")
                if !waiting { notify("예약 메시지를 보내지 못했습니다", "\(item.chatName): \(error)") }
            } catch {
                try? store.finish(item.id, .failed, note: "\(error)")
                notify("예약 메시지를 보내지 못했습니다", "\(item.chatName): \(error)")
            }
        }

        private func notify(_ title: String, _ body: String) {
            print("\(title) - \(body)")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            // Text is passed as arguments, never inserted into the script.
            process.arguments = ["-e", "on run argv", "-e",
                                 "display notification (item 2 of argv) with title (item 1 of argv)",
                                 "-e", "end run", title, body]
            try? process.run()
            process.waitUntilExit()
        }
    }
}

private func timeText(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    return formatter.string(from: date)
}
