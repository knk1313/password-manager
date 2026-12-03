import Foundation

public enum Expiry {
    public static let warningDays = 14

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    static var formatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }

    public static func parse(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil,
              let date = formatter.date(from: trimmed),
              formatter.string(from: date) == trimmed
        else { return nil }
        return calendar.startOfDay(for: date)
    }

    public static func format(_ date: Date) -> String {
        formatter.string(from: date)
    }

    public static func day(_ date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    public static func daysLeft(until expiry: Date, from now: Date) -> Int {
        calendar.dateComponents([.day], from: day(now), to: day(expiry)).day ?? 0
    }

    public enum Status: Equatable, Sendable {
        case valid
        case soon(days: Int)
        case expired
    }

    public static func status(of expiry: Date?, at now: Date) -> Status? {
        guard let expiry else { return nil }
        let days = daysLeft(until: expiry, from: now)
        if days <= 0 { return .expired }
        if days <= warningDays { return .soon(days: days) }
        return .valid
    }

    public static func describe(_ expiry: Date, at now: Date) -> String {
        let date = format(expiry)
        switch status(of: expiry, at: now) {
        case .expired: return "\(date)（期限切れ）"
        case .soon(let days): return "\(date)（あと\(days)日）"
        default: return date
        }
    }
}
