import Foundation
import Testing
@testable import KakaoCore

private func withStore(_ body: (ScheduleStore, String) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sched-\(UUID().uuidString)").path
    defer { try? FileManager.default.removeItem(atPath: directory) }
    try body(ScheduleStore(directory: directory), directory)
}

private let base = Date(timeIntervalSince1970: 1_800_000_000)

@Test func dueMessagesAreClaimedOnce() throws {
    try withStore { store, directory in
        _ = try store.add(chatId: 1, chatName: "a", text: "둘째", at: base.addingTimeInterval(10))
        _ = try store.add(chatId: 1, chatName: "a", text: "첫째", at: base)
        let early = try store.claim(now: base.addingTimeInterval(-1))
        #expect(early.next == nil && early.missed.isEmpty)
        let now = base.addingTimeInterval(20)
        let first = try store.claim(now: now).next
        let second = try store.claim(now: now).next
        let third = try store.claim(now: now).next
        #expect(first?.text == "첫째" && second?.text == "둘째" && third == nil)
        let states = try store.load().map(\.status)
        #expect(states == [.sending, .sending])
        let mode = try FileManager.default.attributesOfItem(atPath: directory + "/schedule.json")[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }
}

@Test func lateMessagesAreNeverSent() throws {
    try withStore { store, _ in
        _ = try store.add(chatId: 1, chatName: "a", text: "늦음", at: base)
        let late = try store.claim(now: base.addingTimeInterval(ScheduleStore.grace + 1))
        #expect(late.next == nil && late.missed.map(\.text) == ["늦음"])
        // the clock going back must not revive it
        let again = try store.claim(now: base)
        #expect(again.next == nil)
    }
}

@Test func onlyPendingMessagesCanBeCancelled() throws {
    try withStore { store, _ in
        let item = try store.add(chatId: 1, chatName: "a", text: "x", at: base)
        let other = try store.add(chatId: 1, chatName: "a", text: "y", at: base.addingTimeInterval(500))
        _ = try store.claim(now: base)
        let claimed = try store.cancel(item.id)
        let waiting = try store.cancel(other.id)
        #expect(!claimed && waiting)
        try store.finish(item.id, .sent)
        let left = try store.load()
        #expect(left.map(\.status) == [.sent])
    }
}

@Test func futureTimes() throws {
    let now = try #require(TimeParser.parse("2026-12-19 10:00"))
    #expect(TimeParser.parseFuture("+30m", now: now) == now.addingTimeInterval(1800))
    #expect(TimeParser.parseFuture("10:30", now: now) == now.addingTimeInterval(1800))
    #expect(TimeParser.parseFuture("2026-12-19 10:30", now: now) == now.addingTimeInterval(1800))
    for bad in ["09:00", "2026-12-18 10:00", "2026-12-20", "30m", "+0m", "25:00", "내일"] {
        #expect(TimeParser.parseFuture(bad, now: now) == nil)
    }
}

@Test func queuedMessagesRetryUntilTheirDeadline() throws {
    try withStore { store, _ in
        let item = try store.add(chatId: 1, chatName: "a", text: "x", at: base, until: base.addingTimeInterval(1500))
        let late = base.addingTimeInterval(1400)
        let first = try store.claim(now: late).next
        #expect(first?.id == item.id)
        let waiting = try store.retryLater(item.id, note: "busy", countsAsFailure: false)
        #expect(waiting)
        let sameRound = try store.claim(now: late, excluding: [item.id]).next
        #expect(sameRound == nil)
        let nextRound = try store.claim(now: late).next
        #expect(nextRound?.id == item.id)
        _ = try store.retryLater(item.id, note: "busy", countsAsFailure: false)
        let after = try store.claim(now: base.addingTimeInterval(1501))
        #expect(after.next == nil && after.missed.first?.note == "not sent in time: busy")
    }
}

@Test func repeatedFailuresGiveUp() throws {
    try withStore { store, _ in
        let item = try store.add(chatId: 1, chatName: "a", text: "x", at: base, until: base.addingTimeInterval(1500))
        var results: [Bool] = []
        for _ in 0..<3 {
            _ = try store.claim(now: base)
            results.append(try store.retryLater(item.id, note: "no", countsAsFailure: true))
        }
        #expect(results == [true, true, false])
        let end = try store.claim(now: base).next
        #expect(end == nil)
        // a finished message cannot be put back
        try store.finish(item.id, .sent)
        let revived = try store.retryLater(item.id, note: "no", countsAsFailure: false)
        #expect(!revived)
    }
}
