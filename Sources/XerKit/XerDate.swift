/// A date and time as P6 writes it ("2021-10-31 17:00"). P6 gives no time zone, so this is wall-clock time and
/// is compared and subtracted as such, with no daylight saving to shift it.
public struct XerDate: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    /// Minutes since midnight on 1 January 1970.
    public let minutes: Int

    public init(minutes: Int) { self.minutes = minutes }

    public init(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0) {
        minutes = (Self.days(year: year, month: month, day: day) * 24 + hour) * 60 + minute
    }

    /// "yyyy-MM-dd HH:mm", with or without the time and with or without seconds.
    public init?(_ text: String) {
        let digits = Array(text.utf8)
        func number(_ range: Range<Int>) -> Int? {
            guard range.upperBound <= digits.count else { return nil }
            var value = 0
            for byte in digits[range] {
                guard byte >= 48, byte <= 57 else { return nil }
                value = value * 10 + Int(byte - 48)
            }
            return value
        }
        guard digits.count >= 10, digits[4] == UInt8(ascii: "-"), digits[7] == UInt8(ascii: "-"),
              let year = number(0..<4), let month = number(5..<7), let day = number(8..<10),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        var hour = 0, minute = 0
        if digits.count >= 16 {
            guard let h = number(11..<13), let m = number(14..<16), h < 24, m < 60 else { return nil }
            hour = h
            minute = m
        }
        self.init(year: year, month: month, day: day, hour: hour, minute: minute)
    }

    public var year: Int { Self.civil(dayNumber).year }
    public var month: Int { Self.civil(dayNumber).month }
    public var day: Int { Self.civil(dayNumber).day }
    public var hour: Int { (minutes - dayNumber * 1440) / 60 }
    public var minute: Int { (minutes - dayNumber * 1440) % 60 }

    /// Days since 1 January 1970, rounding down.
    var dayNumber: Int { minutes >= 0 ? minutes / 1440 : (minutes - 1439) / 1440 }

    /// "2021-10-31 17:00", as P6 writes it.
    public var description: String {
        let (year, month, day) = Self.civil(dayNumber)
        return "\(pad(year, 4))-\(pad(month))-\(pad(day)) \(pad(hour)):\(pad(minute))"
    }

    /// "31 Oct 2021".
    public var dayText: String {
        let (year, month, day) = Self.civil(dayNumber)
        return "\(day) \(Self.monthNames[month - 1]) \(year)"
    }

    /// Calendar days from another date to this one, in fractions of a day.
    public func days(since other: XerDate) -> Double { Double(minutes - other.minutes) / 1440 }

    public static func < (a: XerDate, b: XerDate) -> Bool { a.minutes < b.minutes }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let date = XerDate(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a date: \(text)"))
        }
        self = date
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }

    static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    // Howard Hinnant's days-from-civil and its inverse: proleptic Gregorian, with no Foundation calendar or zone.
    static func days(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    static func civil(_ days: Int) -> (year: Int, month: Int, day: Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let mp = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }
}

private func pad(_ value: Int, _ width: Int = 2) -> String {
    let text = String(value)
    return String(repeating: "0", count: max(0, width - text.count)) + text
}
