import Foundation

/// Copies one person's daily post from a chat to another, only when it is nothing but links.
public struct RelayRule: Codable, Sendable {
    public let name: String
    public let fromChat: Int64
    public let sender: Int64
    public let toChat: Int64
    public let toName: String
    /// Every link must be this followed by letters and digits only.
    public let linkPrefix: String
    public let linkCount: Int
    /// Local time window, e.g. "00:00" to "00:30".
    public let from: String
    public let until: String

    public enum Verdict: Equatable, Sendable {
        case nothing
        case copy(String)
        /// A post looks like the daily one but does not have the expected form.
        case unexpected
    }

    /// Judge the sender's posts of the day, oldest first.
    public func judge(_ posts: [String]) -> Verdict {
        if let post = posts.first(where: isExactList) { return .copy(post) }
        // Single links are ordinary chat; several of them were probably meant to be the list.
        let looksLikeList = posts.contains { $0.components(separatedBy: linkPrefix).count - 1 >= 3 }
        return looksLikeList ? .unexpected : .nothing
    }

    /// Each non-empty line is an optional number and one link, with the expected number of distinct links.
    func isExactList(_ text: String) -> Bool {
        let pattern = #"^(?:\d{1,2}[.)]?\s+)?"# + NSRegularExpression.escapedPattern(for: linkPrefix) + #"[A-Za-z0-9]+$"#
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.allSatisfy({ $0.range(of: pattern, options: .regularExpression) != nil }) else { return false }
        let links = Set(lines.compactMap { $0.split(separator: " ").last })
        return lines.count == linkCount && links.count == linkCount
    }

    /// The window on the day of `now`, or nil outside it.
    public func window(now: Date, calendar: Calendar = .current) -> (start: Date, end: Date)? {
        func moment(_ text: String) -> Date? {
            let parts = text.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2 else { return nil }
            return calendar.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: now)
        }
        guard let start = moment(from), let end = moment(until), start <= now, now < end else { return nil }
        return (start, end)
    }

    public static func load(path: String = NSHomeDirectory() + "/.kakaocli/relay.json") throws -> [RelayRule] {
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        return try JSONDecoder().decode([RelayRule].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    }
}
