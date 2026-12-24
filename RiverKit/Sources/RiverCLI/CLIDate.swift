#if os(macOS)
import Foundation

enum CLIDate {
    static func period(_ value: String, now: Date = Date(), timeZone: TimeZone = .current) -> DateInterval? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        func day(ago days: Int) -> DateInterval? {
            calendar.date(byAdding: .day, value: -days, to: now).flatMap { calendar.dateInterval(of: .day, for: $0) }
        }
        let value = value.lowercased()
        if value == "today" { return day(ago: 0) }
        if value == "yesterday" { return day(ago: 1) }
        if let match = value.wholeMatch(of: #/([0-9]{1,5})d/#) { return Int(match.1).flatMap(day) }
        guard let match = value.wholeMatch(of: #/([0-9]{4})(?:-([0-9]{2})(?:-([0-9]{2}))?)?/#), let year = Int(match.1) else { return nil }
        let month = match.2.flatMap { Int($0) }
        let dayOfMonth = match.3.flatMap { Int($0) }
        let parts = DateComponents(calendar: calendar, timeZone: timeZone, year: year, month: month ?? 1, day: dayOfMonth ?? 1)
        guard parts.isValidDate(in: calendar), let date = calendar.date(from: parts) else { return nil }
        return calendar.dateInterval(of: dayOfMonth != nil ? .day : month != nil ? .month : .year, for: date)
    }
}
#endif
