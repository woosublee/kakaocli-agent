import Foundation

/// A message to send once at a set time.
public struct ScheduledMessage: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable {
        case pending, sending, sent, missed, failed, unconfirmed, skipped, rehearsed
    }

    public let id: Int
    public let chatId: Int64
    public let chatName: String
    public let text: String
    public let at: Date
    public var status: Status = .pending
    public var note: String?
    /// Last moment it may go out. Without it, `ScheduleStore.grace` after `at`.
    public var until: Date?
    /// Skip it when I already sent the chat a message starting with this today.
    public var oncePerDay: String?
    /// Open and check the chat, but send nothing.
    public var rehearse: Bool?
    /// Set for relayed posts, so that each rule acts once a day.
    public var origin: String?
    /// Tries that failed for a reason other than bad timing.
    public var failures: Int?

    public init(id: Int, chatId: Int64, chatName: String, text: String, at: Date,
                until: Date? = nil, oncePerDay: String? = nil, rehearse: Bool? = nil, origin: String? = nil) {
        self.id = id; self.chatId = chatId; self.chatName = chatName; self.text = text; self.at = at
        self.until = until; self.oncePerDay = oncePerDay; self.rehearse = rehearse
        self.origin = origin
    }

    var deadline: Date { until ?? at.addingTimeInterval(ScheduleStore.grace) }
}

/// Scheduled messages in a private JSON file. Every change holds a file lock.
public struct ScheduleStore: Sendable {
    /// How late a message may still go out. Anything later is never sent.
    public static let grace: TimeInterval = 120
    static let maxFailures = 3

    private let path: String

    public init(directory: String = NSHomeDirectory() + "/.kakaocli") {
        path = directory + "/schedule.json"
    }

    public func load() throws -> [ScheduledMessage] {
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([ScheduledMessage].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    }

    @discardableResult
    public func update<T>(_ change: (inout [ScheduledMessage]) throws -> T) throws -> T {
        let directory = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let lock = open(path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX) == 0 else { throw CocoaError(.fileLocking) }
        defer { close(lock) }

        var items = try load()
        let result = try change(&items)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(items).write(to: URL(fileURLWithPath: path), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        return result
    }

    public func add(chatId: Int64, chatName: String, text: String, at: Date, until: Date? = nil,
                    oncePerDay: String? = nil, rehearse: Bool? = nil) throws -> ScheduledMessage {
        try update { items in
            let item = ScheduledMessage(id: (items.map(\.id).max() ?? 0) + 1, chatId: chatId, chatName: chatName,
                                        text: text, at: at, until: until, oncePerDay: oncePerDay, rehearse: rehearse)
            items.append(item)
            return item
        }
    }

    /// Add a message unless one with the same origin exists. Returns nil when it does.
    public func addOnce(_ origin: String, chatId: Int64, chatName: String, text: String, at: Date, until: Date,
                        oncePerDay: String? = nil, status: ScheduledMessage.Status = .pending) throws -> ScheduledMessage? {
        try update { items in
            guard !items.contains(where: { $0.origin == origin }) else { return nil }
            var item = ScheduledMessage(id: (items.map(\.id).max() ?? 0) + 1, chatId: chatId, chatName: chatName,
                                        text: text, at: at, until: until, oncePerDay: oncePerDay, origin: origin)
            item.status = status
            items.append(item)
            return item
        }
    }

    public func cancel(_ id: Int) throws -> Bool {
        try update { items in
            guard let index = items.firstIndex(where: { $0.id == id && $0.status == .pending }) else { return false }
            items.remove(at: index)
            return true
        }
    }

    public func finish(_ id: Int, _ status: ScheduledMessage.Status, note: String? = nil) throws {
        try update { items in
            guard let index = items.firstIndex(where: { $0.id == id }) else { return }
            items[index].status = status
            items[index].note = note
        }
    }

    /// Put a claimed message back because nothing was sent. The deadline still applies.
    /// Returns false when it has failed too often and was given up.
    public func retryLater(_ id: Int, note: String, countsAsFailure: Bool) throws -> Bool {
        try update { items in
            guard let index = items.firstIndex(where: { $0.id == id && $0.status == .sending }) else { return false }
            if countsAsFailure { items[index].failures = (items[index].failures ?? 0) + 1 }
            let giveUp = (items[index].failures ?? 0) >= Self.maxFailures
            items[index].status = giveUp ? .failed : .pending
            items[index].note = note
            return !giveUp
        }
    }

    /// Claim the next message that is due, marking it `sending` first so that a crash can
    /// never send it twice. Also reports messages that are now too late.
    public func claim(now: Date = Date(), excluding tried: Set<Int> = []) throws -> (next: ScheduledMessage?, missed: [ScheduledMessage]) {
        // Skip the lock and the write when nothing is due.
        guard try load().contains(where: { $0.status == .pending && $0.at <= now }) else { return (nil, []) }
        return try update { items in
            var missed: [ScheduledMessage] = []
            for index in items.indices where items[index].status == .pending
                && now > items[index].deadline {
                items[index].status = .missed
                items[index].note = "not sent in time" + (items[index].note.map { ": \($0)" } ?? "")
                missed.append(items[index])
            }
            let due = items.indices.filter {
                items[$0].status == .pending && items[$0].at <= now && !tried.contains(items[$0].id)
            }
            guard let index = due.min(by: { items[$0].at < items[$1].at }) else { return (nil, missed) }
            items[index].status = .sending
            return (items[index], missed)
        }
    }
}
