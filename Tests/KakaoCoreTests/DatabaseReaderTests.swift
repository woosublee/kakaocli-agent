import CSQLCipher
import Foundation
import Testing
@testable import KakaoCore

/// A small unencrypted database with the same columns the reader uses.
private func withFixture(_ body: (DatabaseReader) throws -> Void) throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("kakao-\(UUID().uuidString).db").path
    defer { try? FileManager.default.removeItem(atPath: path) }
    let members = try PropertyListSerialization.data(fromPropertyList: [10, 11], format: .binary, options: 0)
    let hex = members.map { String(format: "%02x", $0) }.joined()
    var db: OpaquePointer?
    #expect(sqlite3_open(path, &db) == SQLITE_OK)
    let result = sqlite3_exec(db, """
        CREATE TABLE NTChatContext(userId INTEGER);
        INSERT INTO NTChatContext VALUES(1);
        CREATE TABLE NTUser(userId INTEGER, linkId INTEGER, displayName TEXT, friendNickName TEXT, nickName TEXT);
        INSERT INTO NTUser VALUES(10,0,'민수','',''),(11,0,'','지영',''),(20,0,'광고채널','',''),
                                 (30,77,'','','오픈닉'),(10,77,'','','민수오픈');
        CREATE TABLE NTOpenLink(linkId INTEGER, linkName TEXT);
        INSERT INTO NTOpenLink VALUES(77,'개발 오픈방');
        CREATE TABLE NTChatRoom(chatId INTEGER, linkId INTEGER, type INTEGER, chatName TEXT, displayMemberIds BLOB,
            directChatMemberUserId INTEGER, activeMembersCount INTEGER, lastLogId INTEGER, lastUpdatedAt INTEGER,
            countOfNewMessage INTEGER);
        INSERT INTO NTChatRoom VALUES
            (100,0,0,'',NULL,10,2,1,600,0),(101,0,1,'',X'\(hex)',0,5,1,500,0),(102,0,2,'',NULL,20,2,1,400,0),
            (103,77,4,'',NULL,0,300,1,300,0),(104,0,5,'',NULL,0,1,1,200,0),(105,0,1,'민수 가족방',NULL,0,3,1,100,0),
            (106,0,1,'',X'\(hex)',0,3,1,50,0);
        CREATE TABLE NTChatMeta(chatId INTEGER, type INTEGER, content TEXT);
        INSERT INTO NTChatMeta VALUES(100,1,'공지'),(105,3,'공용 이름'),(106,3,'업무방');
        CREATE TABLE NTChatMessage(logId INTEGER, chatId INTEGER, authorId INTEGER, message TEXT, type INTEGER,
            sentAt INTEGER, attachment TEXT);
        INSERT INTO NTChatMessage VALUES
            (1,100,10,'회의 100% 확정',1,1000,''),(2,100,1,'회의 1000 확인',1,1000,''),
            (3,103,30,'안녕',1,1001,''),(4,103,10,'반가워',1,1002,''),
            (5,100,10,'비밀 회의',16385,1003,''),(6,102,20,'회의 할인',1,1004,''),
            (7,100,10,'네',26,1005,'{"src_message":"원문"}'),(8,100,10,'',18,1006,'{"name":"a.pdf"}');
        """, nil, nil, nil)
    #expect(result == SQLITE_OK)
    sqlite3_close(db)
    let reader = DatabaseReader(databasePath: path)
    try reader.open()
    defer { reader.close() }
    try body(reader)
}

private func filter(_ change: (inout MessageFilter) -> Void) -> MessageFilter {
    var f = MessageFilter()
    change(&f)
    return f
}

@Test func chatNamesAndTypes() throws {
    try withFixture { reader in
        let chats = try reader.chats(limit: nil)
        #expect(chats.map(\.displayName) == ["민수", "민수, 지영 외 2명", "광고채널", "개발 오픈방", "나와의 채팅", "민수 가족방", "업무방"])
        #expect(chats.map(\.type) == [.direct, .group, .channel, .openChat, .selfChat, .group, .group])
        let got1 = try reader.chats(limit: 2).count
        #expect(got1 == 2)
    }
}

@Test func sharedTitleIdentifiesTheRoom() throws {
    try withFixture { reader in
        let labels = try reader.chatLabels()
        #expect(SendTarget.identifies("업무방", chatId: 106, among: labels))
        #expect(SendTarget.identifies("민수 가족방", chatId: 105, among: labels))
        #expect(!SendTarget.identifies("공용 이름", chatId: 105, among: labels))
    }
}

@Test func openChatSendersUseRoomProfile() throws {
    try withFixture { reader in
        let open = try reader.messages(filter { $0.chatId = 103 })
        #expect(open.map(\.senderName) == ["민수오픈", "오픈닉"])
        let got2 = try reader.messages(filter { $0.chatId = 100 }).last?.senderName
        #expect(got2 == "민수")
    }
}

@Test func deletedTextIsHiddenByDefault() throws {
    try withFixture { reader in
        let hidden = try reader.messages(filter { $0.chatId = 100 }).first { $0.id == 5 }
        #expect(hidden?.isDeleted == true && hidden?.text == nil && hidden?.type == .text)
        let got3 = try reader.messages(filter { $0.keywords = ["비밀"] }).isEmpty
        #expect(got3)
        let got4 = try reader.messages(filter { $0.keywords = ["비밀"]; $0.includeDeleted = true }).first?.text
        #expect(got4 == "비밀 회의")
    }
}

@Test func keywordsAreLiteralAndCombineWithOr() throws {
    try withFixture { reader in
        let got5 = try reader.messages(filter { $0.keywords = ["100%"] }).map(\.id)
        #expect(got5 == [1])
        let got6 = try reader.messages(filter { $0.keywords = ["안녕", "확인"] }).map(\.id)
        #expect(got6 == [3, 2])
        let got7 = try reader.messages(filter { $0.keywords = ["안녕".decomposedStringWithCanonicalMapping] }).map(\.id)
        #expect(got7 == [3])
        let got8 = try reader.messages(filter { $0.keywords = ["회의"]; $0.excludeChannels = true }).map(\.id)
        #expect(got8 == [2, 1])
    }
}

@Test func pagingAndRange() throws {
    try withFixture { reader in
        let all = try reader.messages(filter { _ in }).map(\.id)
        #expect(all == [8, 7, 6, 5, 4, 3, 2, 1])
        // 1 and 2 share a second: paging must neither skip nor repeat them
        let got9 = try reader.messages(filter { $0.beforeMessageId = 2 }).map(\.id)
        #expect(got9 == [1])
        let got10 = try reader.messages(filter { $0.since = Date(timeIntervalSince1970: 1001); $0.until = Date(timeIntervalSince1970: 1003) }).map(\.id)
        #expect(got10 == [4, 3])
        #expect(throws: KakaoError.self) { try reader.messages(filter { $0.beforeMessageId = 999 }) }
    }
}

@Test func repliesAndFiles() throws {
    try withFixture { reader in
        let messages = try reader.messages(filter { $0.chatId = 100; $0.limit = 2 })
        #expect(messages.map(\.type) == [.file, .reply])
        #expect(messages[0].fileName == "a.pdf")
        #expect(messages[1].replyTo == "원문")
    }
}

@Test func chatMatching() throws {
    try withFixture { reader in
        let chats = try reader.chats(limit: nil)
        let got11 = try ChatMatcher.resolve("민수", in: chats).id
        #expect(got11 == 100)
        let got12 = try ChatMatcher.resolve("가족", in: chats).id
        #expect(got12 == 105)
        let spaced = try ChatMatcher.resolve("개발오픈 방", in: chats).id
        #expect(spaced == 103)
        #expect(throws: ChatLookupError.self) { try ChatMatcher.resolve("민", in: chats) }
        #expect(throws: ChatLookupError.self) { try ChatMatcher.resolve("없는방", in: chats) }
    }
}

@Test func timeParsing() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    #expect(TimeParser.parse("2h", now: now) == now.addingTimeInterval(-7200))
    #expect(TimeParser.parse("2026-12-18") != nil)
    #expect(TimeParser.parse("2026-12-18 09:00") != nil)
    for bad in ["abc", "", "-3d", "2026-13-40", "7"] { #expect(TimeParser.parse(bad, now: now) == nil) }
}

@Test func titlesMustIdentifyOneChat() throws {
    let labels = [
        ChatLabel(chatId: 1, type: .direct, name: "민수", memberNames: []),
        ChatLabel(chatId: 2, type: .group, name: nil, memberNames: ["민수", "지영"]),
        ChatLabel(chatId: 3, type: .direct, name: "지영", memberNames: []),
        ChatLabel(chatId: 4, type: .openDirect, name: "지영", memberNames: []),
        ChatLabel(chatId: 5, type: .group, name: nil, memberNames: []),
    ]
    #expect(SendTarget.identifies("민수", chatId: 1, among: labels))
    #expect(SendTarget.identifies("지영, 민수", chatId: 2, among: labels))
    #expect(!SendTarget.identifies("지영", chatId: 3, among: labels))
    #expect(!SendTarget.identifies("민수", chatId: 2, among: labels))
    #expect(!SendTarget.identifies("", chatId: 5, among: labels))
}

@Test func windowMustShowRecentTexts() {
    let long = String(repeating: "가", count: 200)
    #expect(SendTarget.windowShows(["네", "회의"], visible: ["회의", "네", "x"]))
    #expect(!SendTarget.windowShows(["네", "회의"], visible: ["네"]))
    #expect(!SendTarget.windowShows([], visible: ["네"]))
    #expect(SendTarget.windowShows([long], visible: [String(long.prefix(120)) + "..."]))
    #expect(!SendTarget.windowShows(["회의"], visible: ["회의 취소"]))
}

@Test func rowsAreSearchedOutwards() {
    #expect(SendTarget.searchOrder(count: 5, from: 2) == [2, 1, 3, 0, 4])
    #expect(SendTarget.searchOrder(count: 3, from: 99) == [2, 1, 0])
    #expect(SendTarget.searchOrder(count: 0, from: 0).isEmpty)
}

@Test func sentMessagesAreConfirmedInTheirChat() throws {
    try withFixture { reader in
        let found = try reader.sentMessageId("회의 1000 확인", chatId: 100, after: 1)
        #expect(found == 2)
        let old = try reader.sentMessageId("회의 1000 확인", chatId: 100, after: 2)
        #expect(old == nil)
        let elsewhere = try reader.sentMessageId("회의 1000 확인", chatId: 103, after: 0)
        #expect(elsewhere == nil)
        let notMine = try reader.sentMessageId("회의 100% 확정", chatId: 100, after: 0)
        #expect(notMine == nil)
        let last = try reader.lastMessageId(chatId: 100)
        #expect(last == 8)
        let texts = try reader.recentTexts(chatId: 100, limit: 3)
        #expect(texts == ["회의 1000 확인", "회의 100% 확정"])
    }
}

@Test func sameTitlesAreToldApartByLastMessage() {
    let long = "내일 오후 세 시에 회의실에서 만나요. 자료는 제가 준비하겠습니다."
    #expect(SendTarget.pickRow(previews: ["네", "회의 자료"], newest: "회의\n자료", sameTitleNewest: ["네", nil]) == 1)
    #expect(SendTarget.pickRow(previews: ["x", String(long.prefix(25)) + "…"], newest: long, sameTitleNewest: ["x"]) == 1)
    // two rows look alike, another room has the same newest text, or nothing to compare
    #expect(SendTarget.pickRow(previews: ["네", "네"], newest: "네", sameTitleNewest: [nil]) == nil)
    #expect(SendTarget.pickRow(previews: ["네", "x"], newest: "네", sameTitleNewest: ["네"]) == nil)
    #expect(SendTarget.pickRow(previews: ["", "네"], newest: nil, sameTitleNewest: []) == nil)
    #expect(SendTarget.pickRow(previews: ["내일"], newest: long, sameTitleNewest: []) == nil)
}

@Test func newestTextIsNilForOtherKinds() throws {
    try withFixture { reader in
        let file = try reader.newestText(chatId: 100)
        #expect(file == nil)
        let text = try reader.newestText(chatId: 103)
        #expect(text == "반가워")
    }
}

@Test func messagesSentTodayAreFound() throws {
    try withFixture { reader in
        let start = Date(timeIntervalSince1970: 1000)
        let mine = try reader.didSend(prefix: "회의 1000", chatId: 100, since: start)
        let later = try reader.didSend(prefix: "회의 1000", chatId: 100, since: start.addingTimeInterval(1))
        let others = try reader.didSend(prefix: "회의 100%", chatId: 100, since: start)
        let elsewhere = try reader.didSend(prefix: "회의 1000", chatId: 103, since: start)
        #expect(mine && !later && !others && !elsewhere)
    }
}
