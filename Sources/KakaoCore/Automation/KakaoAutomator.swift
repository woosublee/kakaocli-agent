import AppKit
import ApplicationServices
import Foundation

/// Sends messages through the KakaoTalk window without activating the app or posting
/// keyboard or mouse events. A chat window is opened when needed and closed again.
///
/// The background route (row menu > open chat, AXSelectedText, Send button) follows
/// openkakao-cli (MIT, Copyright (c) 2026 Lucas (JungHoonGhae)),
/// https://github.com/JungHoonGhae/openkakao-cli
public final class KakaoAutomator {
    public static let bundleId = "com.kakao.KakaoTalkMac"

    private let reader: DatabaseReader
    private let pid: pid_t
    private let app: AXUIElement

    public init(reader: DatabaseReader) throws {
        guard AXIsProcessTrusted() else { throw AutomationError.noPermission }
        guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleId).first else {
            throw AutomationError.notReady("KakaoTalk is not running")
        }
        self.reader = reader
        pid = running.processIdentifier
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 3)
    }

    /// Send a message. With `rehearse`, everything except typing and sending is done.
    /// Returns the database ID of the new message.
    @discardableResult
    public func send(_ message: String, to chatId: Int64, rehearse: Bool = false) throws -> Int64? {
        let lock = try Self.acquireLock()
        defer { close(lock) }
        let frontmost = NSWorkspace.shared.frontmostApplication
        defer { giveBackFocus(to: frontmost) }

        let row = try findRow(chatId)
        let alreadyOpen = try openedWindow(row, chatId: chatId)
        let window = try alreadyOpen ?? openWindow(row)
        defer { if alreadyOpen == nil { _ = AXHelpers.closeWindow(window) } }

        try verify(window, shows: chatId)
        let (input, button) = try composer(of: window)
        guard AXHelpers.value(input) == "" else { throw AutomationError.draftPresent }
        if rehearse { return nil }

        let baseline = try reader.lastMessageId(chatId: chatId)
        try type(message, into: input, button: button)
        // Last look before the step that cannot be undone.
        guard AXHelpers.title(window) == row.title, AXHelpers.value(input) == message else {
            clear(input, ifEqualTo: message)
            throw AutomationError.notSent("the chat window changed before sending")
        }
        _ = AXHelpers.performAction(button, kAXPressAction as String)
        return try confirm(message, chatId: chatId, after: baseline, input: input)
    }

    /// Why this is a bad moment to open a chat window, or nil when nothing is in the way.
    public func busyReason() -> String? {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        if session?["CGSSessionScreenIsLocked"] as? Bool == true { return "the screen is locked" }
        guard let anyInput = CGEventType(rawValue: ~0) else { return nil }
        let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyInput)
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, idle < 20 {
            return "KakaoTalk is in use"
        }
        if idle < 5, let mouse = CGEvent(source: nil)?.location, windowFrames().contains(where: { $0.contains(mouse) }) {
            return "the mouse is over KakaoTalk"
        }
        return nil
    }

    private func windowFrames() -> [CGRect] {
        AXHelpers.windows(app).compactMap(frame)
    }

    /// Check that the chat can be identified in the chat list, without opening it.
    public func locate(_ chatId: Int64) throws {
        _ = try findRow(chatId)
    }

    // MARK: - Finding the chat

    private struct Row {
        let title: String
        let cell: AXUIElement
        let list: AXUIElement
        /// Other rooms carry the same title, so the title alone proves nothing.
        var sharesTitle = false
    }

    private func findRow(_ chatId: Int64) throws -> Row {
        let labels = try reader.chatLabels()
        guard let position = labels.firstIndex(where: { $0.chatId == chatId }) else {
            throw AutomationError.chatNotFound("no chat with ID \(chatId)")
        }
        let target = labels[position]
        guard target.type != .channel, target.type != .system else {
            throw AutomationError.chatNotFound("chat \(chatId) is a \(target.type.rawValue), not a conversation")
        }
        let main = try mainWindow()
        if let row = scan(main, target, position, labels) { return row }
        // The friends or settings tab may be showing.
        if let tab = AXHelpers.children(main).first(where: { AXHelpers.identifier($0) == "chatrooms" }) {
            _ = AXHelpers.performAction(tab, kAXPressAction as String)
            if let row = wait(3, { self.scan(main, target, position, labels) }) { return row }
        }
        throw AutomationError.chatNotFound(
            "chat \(target.chatId) could not be identified with certainty in KakaoTalk's chat list")
    }

    private func scan(_ main: AXUIElement, _ target: ChatLabel, _ position: Int, _ labels: [ChatLabel]) -> Row? {
        guard let list = AXHelpers.chatListScrollArea(main), let table = AXHelpers.chatListTable(main) else { return nil }
        let rows = AXHelpers.children(table).filter { AXHelpers.role($0) == "AXRow" }
        var sameTitle: [Row] = []
        var others: [ChatLabel] = []
        for index in SendTarget.searchOrder(count: rows.count, from: position) {
            guard let cell = AXHelpers.children(rows[index]).first else { continue }
            let items = AXHelpers.children(cell)
            guard let title = items.first(where: { AXHelpers.role($0) == "AXStaticText" }).flatMap(AXHelpers.value)
            else { continue }
            if target.type == .selfChat {
                // The self-chat carries my own name, so only its badge identifies it.
                let isSelf = items.contains {
                    AXHelpers.role($0) == "AXImage" && (AXHelpers.description($0) ?? "").contains("badge me")
                }
                if isSelf { return Row(title: title, cell: cell, list: list) }
            } else if target.matches(title: title) {
                if SendTarget.identifies(title, chatId: target.chatId, among: labels) {
                    return Row(title: title, cell: cell, list: list)
                }
                others = labels.filter { $0.chatId != target.chatId && $0.matches(title: title) }
                sameTitle.append(Row(title: title, cell: cell, list: list, sharesTitle: true))
                if sameTitle.count > others.count { break }  // every room with this title was seen
            }
        }
        guard !sameTitle.isEmpty, let newest = try? reader.newestText(chatId: target.chatId) else { return nil }
        let othersNewest = others.map { try? reader.newestText(chatId: $0.chatId) }
        return SendTarget.pickRow(previews: sameTitle.map(preview), newest: newest, sameTitleNewest: othersNewest)
            .map { sameTitle[$0] }
    }

    /// The last message as the chat list shows it.
    private func preview(_ row: Row) -> String {
        AXHelpers.children(row.cell).filter { AXHelpers.role($0) == "AXScrollArea" }.flatMap(AXHelpers.children)
            .first { AXHelpers.role($0) == "AXTextArea" }.flatMap(AXHelpers.value) ?? ""
    }

    private func mainWindow() throws -> AXUIElement {
        func find() -> AXUIElement? {
            AXHelpers.windows(app).first { AXHelpers.identifier($0) == "Main Window" }
        }
        if find() == nil { pressMenuBarItem(menus: ["창", "Window"], items: ["채팅", "Chats"]) }
        guard let window = wait(3, find) else {
            var value: AnyObject?
            let status = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
            let count = (value as? [AnyObject])?.count ?? 0
            throw AutomationError.notReady(status == .success
                ? "KakaoTalk's main window is not available on this desktop (\(count) other windows)"
                : "macOS did not let kakaocli read KakaoTalk's windows (AX error \(status.rawValue))")
        }
        let isLogin = AXHelpers.children(window).contains { AXHelpers.identifier($0) == "Logo" }
            || !AXHelpers.children(window).contains { AXHelpers.identifier($0) == "chatrooms" }
        guard !isLogin else { throw AutomationError.notReady("KakaoTalk is logged out") }
        return window
    }

    private func pressMenuBarItem(menus: [String], items: [String]) {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &value) == .success, let bar = value
        else { return }
        let menu = AXHelpers.children(bar as! AXUIElement).first { menus.contains(AXHelpers.title($0) ?? "") }
        let item = menu.flatMap { AXHelpers.children($0).first }.map(AXHelpers.children)?
            .first { items.contains(AXHelpers.title($0) ?? "") }
        if let item { _ = AXHelpers.performAction(item, kAXPressAction as String) }
    }

    // MARK: - Chat window

    private func chatWindows(titled title: String) -> [AXUIElement] {
        AXHelpers.windows(app).filter { AXHelpers.identifier($0) != "Main Window" && AXHelpers.title($0) == title }
    }

    /// The chat's window if it is open already. With a shared title, only its messages tell.
    private func openedWindow(_ row: Row, chatId: Int64) throws -> AXUIElement? {
        let found = chatWindows(titled: row.title)
        if row.sharesTitle { return try found.first { try isShowing($0, chatId: chatId) } }
        guard found.count < 2 else { throw AutomationError.notSent("two open windows share the chat's name") }
        return found.first
    }

    private func openWindow(_ row: Row) throws -> AXUIElement {
        guard wait(3, { self.menuWindows().isEmpty ? true : nil }) == true else {
            throw AutomationError.notReady("a KakaoTalk menu is open; close it and try again")
        }
        // The menu of a row outside the visible list opens where it cannot be read.
        let restoreScroll = try scrollIntoView(row)
        defer { restoreScroll() }
        let before = chatWindows(titled: row.title)
        // This call may time out although the menu opened, so its result is not checked.
        AXUIElementSetMessagingTimeout(row.cell, 1)
        _ = AXHelpers.performAction(row.cell, kAXShowMenuAction as String)
        guard let menu = wait(2, { self.openMenu(near: row.cell) }) else {
            throw AutomationError.notReady("the chat's menu did not open")
        }
        let items = AXHelpers.children(menu).filter {
            ["채팅방 열기", "Open chat", "Open Chat"].contains(AXHelpers.title($0) ?? "")
        }
        guard items.count == 1 else {
            _ = AXHelpers.performAction(menu, kAXCancelAction as String)
            _ = wait(3) { self.menuWindows().isEmpty ? true : nil }
            throw AutomationError.notReady("the chat's menu has no 'open chat' item")
        }
        _ = AXHelpers.performAction(items[0], kAXPressAction as String)
        let opened = wait(5) {
            self.chatWindows(titled: row.title).first { window in !before.contains { CFEqual($0, window) } }
        }
        guard let window = opened else {
            throw AutomationError.notReady("the chat window did not open")
        }
        return window
    }

    /// Move the chat list through its scroll bar (no mouse events) until the row shows.
    /// Returns a closure that puts the list back.
    private func scrollIntoView(_ row: Row) throws -> () -> Void {
        func isVisible() -> Bool {
            guard let area = frame(row.list), let cell = frame(row.cell) else { return false }
            return area.contains(CGPoint(x: cell.midX, y: cell.midY))
        }
        if isVisible() { return {} }
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(row.list, kAXVerticalScrollBarAttribute as CFString, &value) == .success,
              let value, let area = frame(row.list), let cell = frame(row.cell),
              let table = AXHelpers.children(row.list).first(where: { AXHelpers.role($0) == "AXTable" }).flatMap(frame),
              table.height > area.height
        else { throw AutomationError.notReady("the chat list could not be scrolled") }
        let bar = value as! AXUIElement
        var before: AnyObject?
        AXUIElementCopyAttributeValue(bar, kAXValueAttribute as CFString, &before)
        let restore = { if let before { _ = AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, before) } }

        let position = (cell.midY - table.minY - area.height / 2) / (table.height - area.height)
        AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, min(max(position, 0), 1) as CFTypeRef)
        guard wait(2, { isVisible() ? true : nil }) == true else {
            restore()
            throw AutomationError.notReady("the chat could not be scrolled into view")
        }
        return restore
    }

    private func frame(_ element: AXUIElement) -> CGRect? {
        guard let origin = AXHelpers.position(element), let size = AXHelpers.size(element) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private func openMenu(near cell: AXUIElement) -> AXUIElement? {
        for parent in [app, cell] {
            if let menu = AXHelpers.children(parent).first(where: { AXHelpers.role($0) == "AXMenu" }) { return menu }
        }
        for bounds in menuWindows() {
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(app, Float(bounds.midX), Float(bounds.minY + 12), &hit) == .success
            else { continue }
            for _ in 0..<8 {
                guard let element = hit else { break }
                if AXHelpers.role(element) == "AXMenu" { return element }
                hit = AXHelpers.parent(element)
            }
        }
        return nil
    }

    /// Context menus can be missing from the AX tree but show up as windows on a menu layer.
    private func menuWindows() -> [CGRect] {
        let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return all.compactMap { info in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                  let layer = info[kCGWindowLayer as String] as? Int, layer >= 100,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
    }

    private func verify(_ window: AXUIElement, shows chatId: Int64) throws {
        let matched = try waitThrowing(5) { try self.isShowing(window, chatId: chatId) ? true : nil }
        guard matched == true else {
            throw AutomationError.notSent("the open window does not show this chat's latest messages")
        }
    }

    private func isShowing(_ window: AXUIElement, chatId: Int64) throws -> Bool {
        SendTarget.windowShows(try reader.recentTexts(chatId: chatId, limit: 3), visible: visibleTexts(window))
    }

    private func visibleTexts(_ window: AXUIElement) -> [String] {
        guard let table = AXHelpers.chatListTable(window) else { return [] }
        return AXHelpers.children(table).suffix(40).flatMap { row in
            AXHelpers.children(row).flatMap(AXHelpers.children)
                .filter { AXHelpers.role($0) == "AXTextArea" }.compactMap(AXHelpers.value)
        }
    }

    /// The input field is the text area after the message table; the notice on top has one too.
    private func composer(of window: AXUIElement) throws -> (input: AXUIElement, button: AXUIElement) {
        let items = AXHelpers.children(window)
        let buttons = items.filter { ["전송", "Send"].contains(AXHelpers.title($0) ?? "") && AXHelpers.role($0) == "AXButton" }
        let inputs = items.filter { AXHelpers.role($0) == "AXScrollArea" }
            .flatMap(AXHelpers.children)
            .filter { AXHelpers.role($0) == "AXTextArea" && isSettable($0) }
        guard buttons.count == 1, inputs.count == 1 else {
            throw AutomationError.notSent("the message field was not clear (\(inputs.count) fields, \(buttons.count) send buttons)")
        }
        return (inputs[0], buttons[0])
    }

    private func isSettable(_ element: AXUIElement) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success
            && settable.boolValue
    }

    // MARK: - Typing and confirming

    private func type(_ message: String, into input: AXUIElement, button: AXUIElement) throws {
        AXUIElementSetAttributeValue(input, kAXSelectedTextAttribute as CFString, message as CFTypeRef)
        let ready = wait(2) {
            AXHelpers.value(input) == message && AXHelpers.boolAttribute(button, kAXEnabledAttribute as String) == true
                ? true : nil
        }
        guard ready == true else {
            clear(input, ifEqualTo: message)
            throw AutomationError.notSent("the message did not appear in the input field as written")
        }
    }

    private func clear(_ input: AXUIElement, ifEqualTo message: String) {
        if AXHelpers.value(input) == message { _ = AXHelpers.setValue(input, "") }
    }

    /// The database is the proof: KakaoTalk stores the message under its chat once the server has it.
    private func confirm(_ message: String, chatId: Int64, after baseline: Int64, input: AXUIElement) throws -> Int64 {
        let sent = try? waitThrowing(15) {
            try self.reader.sentMessageId(message, chatId: chatId, after: baseline)
        }
        if let id = sent ?? nil { return id }
        if AXHelpers.value(input) == message {
            clear(input, ifEqualTo: message)
            // The press had no visible effect, yet a late send cannot be ruled out.
        }
        throw AutomationError.unconfirmed
    }

    // MARK: - Helpers

    private func giveBackFocus(to previous: NSRunningApplication?) {
        guard let previous, previous.processIdentifier != pid,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
        previous.activate()
    }

    private func wait<T>(_ seconds: TimeInterval, _ check: () -> T?) -> T? {
        try? waitThrowing(seconds) { check() }
    }

    private func waitThrowing<T>(_ seconds: TimeInterval, _ check: () throws -> T?) throws -> T? {
        let deadline = Date().addingTimeInterval(seconds)
        while true {
            if let result = try check() { return result }
            if Date() >= deadline { return nil }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    /// One send at a time, also across processes. The lock ends with the file descriptor.
    private static func acquireLock() throws -> Int32 {
        let path = NSTemporaryDirectory() + "kakaocli-send.lock"
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw AutomationError.notReady("could not create the send lock") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw AutomationError.notReady("another send is in progress")
        }
        return fd
    }
}

public enum AutomationError: Error, CustomStringConvertible {
    case noPermission
    case notReady(String)
    case chatNotFound(String)
    case draftPresent
    case notSent(String)
    case unconfirmed

    public var description: String {
        switch self {
        case .noPermission:
            return "NOT SENT: Accessibility permission is missing for this terminal or app"
        case .notReady(let why), .chatNotFound(let why), .notSent(let why):
            return "NOT SENT: \(why)"
        case .draftPresent:
            return "NOT SENT: the chat has an unsent draft, which was left alone"
        case .unconfirmed:
            return "UNCONFIRMED: Send was pressed but the message did not show up in the database. "
                + "Check KakaoTalk before sending it again."
        }
    }
}
