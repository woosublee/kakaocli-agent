import Foundation
import Testing
@testable import KakaoCore

private let rule = RelayRule(name: "r", fromChat: 1, sender: 2, toChat: 3, toName: "t",
                             linkPrefix: "https://m.example.com/k/", linkCount: 3, from: "00:00", until: "00:30")
private let good = "1 https://m.example.com/k/aB1\n\nhttps://m.example.com/k/cD2\n\n3 https://m.example.com/k/eF3"

@Test func onlyPureLinkListsAreCopied() {
    #expect(rule.judge([good]) == .copy(good))
    #expect(rule.judge(["안녕", "https://m.example.com/k/x1", good]) == .copy(good))
    #expect(rule.judge([]) == .nothing)
    #expect(rule.judge(["https://m.example.com/k/x1", "잡담"]) == .nothing)
    for bad in [
        good + "\n광고입니다",
        good + "\nhttps://evil.example.com/k/a",
        good.replacingOccurrences(of: "eF3", with: "eF3?next=https://evil.example.com"),
        good.replacingOccurrences(of: "eF3", with: "aB1"),
        good + "\n4 https://m.example.com/k/gH4",
        good.replacingOccurrences(of: "\n\n3 ", with: " "),
    ] { #expect(rule.judge([bad]) == .unexpected) }
    // a corrected post still counts after a malformed one
    #expect(rule.judge([good + "\n!", good]) == .copy(good))
}

@Test func relayWindow() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Asia/Seoul"))
    let midnight = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 20)))
    #expect(rule.window(now: midnight, calendar: calendar)?.end == midnight.addingTimeInterval(1800))
    #expect(rule.window(now: midnight.addingTimeInterval(1799), calendar: calendar) != nil)
    #expect(rule.window(now: midnight.addingTimeInterval(1800), calendar: calendar) == nil)
    #expect(rule.window(now: midnight.addingTimeInterval(-1), calendar: calendar) == nil)
}

@Test func relaysActOncePerOrigin() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("relay-\(UUID().uuidString)").path
    defer { try? FileManager.default.removeItem(atPath: directory) }
    let store = ScheduleStore(directory: directory)
    let now = Date()
    let first = try store.addOnce("r day", chatId: 3, chatName: "t", text: "x", at: now, until: now.addingTimeInterval(60))
    let second = try store.addOnce("r day", chatId: 3, chatName: "t", text: "x", at: now, until: now.addingTimeInterval(60))
    #expect(first != nil && second == nil)
}
