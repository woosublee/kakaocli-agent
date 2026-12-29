import Foundation

/// Parses a duration back from now (30m, 24h, 7d, 2w) or a local date (2026-12-18, 2026-12-18 09:00).
public enum TimeParser {
    public static func parse(_ value: String, now: Date = Date()) -> Date? {
        let text = value.trimmingCharacters(in: .whitespaces)
        let units: [Character: Double] = ["s": 1, "m": 60, "h": 3600, "d": 86400, "w": 604_800]
        if let unit = text.lowercased().last.flatMap({ units[$0] }),
           let amount = Double(text.dropLast()), amount.isFinite, amount >= 0 {
            return now.addingTimeInterval(-amount * unit)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.isLenient = false
        for format in ["yyyy-MM-dd", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    /// Parses a time to act at: a date with a time, a time today (18:30) or a delay (+30m).
    public static func parseFuture(_ value: String, now: Date = Date()) -> Date? {
        let text = value.trimmingCharacters(in: .whitespaces)
        let date: Date?
        if text.hasPrefix("+") {
            date = parse(String(text.dropFirst()), now: now).map { now.addingTimeInterval(now.timeIntervalSince($0)) }
        } else if text.contains(":") {
            let day = DateFormatter()
            day.locale = Locale(identifier: "en_US_POSIX")
            day.dateFormat = "yyyy-MM-dd"
            date = parse(text.contains("-") ? text : day.string(from: now) + " " + text)
        } else {
            date = nil  // a date without a time would mean midnight, which is rarely intended
        }
        return date.flatMap { $0 > now ? $0 : nil }
    }
}
