import Foundation

/// A calendar's working time, read from P6's own description of it: the working periods of each day of the
/// week, and the days that differ from the week (holidays, and days worked differently).
///
/// P6 writes it as nested nodes, `(0||name(params)(children))`:
///
///     (0||CalendarData()(
///       (0||DaysOfWeek()(
///         (0||1()())                                      Sunday, no work
///         (0||2()((0||0(s|08:00|f|16:00)())))             Monday, 08:00 to 16:00
///         …))
///       (0||Exceptions()(
///         (0||0(d|44561)())                               27 December 2021 off (days since 30 Dec 1899)
///         (0||1(d|44562)((0||0(s|08:00|f|12:00)())))))))  28 December, the morning only
public struct WorkPattern: Sendable, Hashable {
    /// Working periods for each day of the week, Sunday first, in minutes after midnight.
    public let week: [[Range<Int>]]
    /// Days that differ from the week, by days since 1 January 1970, with their periods (none for a day off).
    public let exceptions: [Int: [Range<Int>]]
    let exceptionDays: [Int]
    /// Running total of each exception's minutes less its weekday's, so a span's exceptions sum in one subtraction.
    let exceptionAdjustments: [Int]
    let weekTotals: [Int]

    public init(week: [[Range<Int>]], exceptions: [Int: [Range<Int>]] = [:]) {
        precondition(week.count == 7)
        self.week = week
        self.exceptions = exceptions
        weekTotals = week.map(Self.total)
        exceptionDays = exceptions.keys.sorted()
        var running = 0
        var adjustments = [0]
        for day in exceptionDays {
            running += Self.total(exceptions[day]!) - weekTotals[Self.weekday(day)]
            adjustments.append(running)
        }
        exceptionAdjustments = adjustments
    }

    /// Reads P6's `clndr_data`; nil if it has no working week in it.
    public init?(p6 definition: String) {
        guard let root = Node.parse(definition) else { return nil }
        guard let days = root.first(named: "DaysOfWeek") else { return nil }
        var week = [[Range<Int>]](repeating: [], count: 7)
        for day in days.children {
            guard let number = Int(day.name), (1...7).contains(number) else { continue }
            week[number - 1] = day.children.compactMap(Self.period)
        }
        var exceptions: [Int: [Range<Int>]] = [:]
        for exception in root.first(named: "Exceptions")?.children ?? [] {
            guard let serial = exception.params["d"].flatMap(Int.init) else { continue }
            exceptions[serial - 25_569] = exception.children.compactMap(Self.period)
        }
        self.init(week: week, exceptions: exceptions)
    }

    /// The working periods of a day (days since 1970), in minutes after its midnight.
    public func periods(onDay day: Int) -> [Range<Int>] { exceptions[day] ?? week[Self.weekday(day)] }

    public func isWorkday(_ date: XerDate) -> Bool { !periods(onDay: date.dayNumber).isEmpty }

    /// Working minutes from one moment to another: negative if the second is earlier.
    public func workingMinutes(from start: XerDate, to end: XerDate) -> Int {
        if end < start { return -workingMinutes(from: end, to: start) }
        let first = start.dayNumber, last = end.dayNumber
        func within(_ day: Int, from: Int, to: Int) -> Int {
            periods(onDay: day).reduce(0) { $0 + max(0, min($1.upperBound, to) - max($1.lowerBound, from)) }
        }
        let startMinute = start.minutes - first * 1440, endMinute = end.minutes - last * 1440
        if first == last { return within(first, from: startMinute, to: endMinute) }
        return within(first, from: startMinute, to: 1440) + whole(first + 1, last) + within(last, from: 0, to: endMinute)
    }

    /// Working minutes on whole days from `from` up to (not including) `to`, without walking them one by one.
    func whole(_ from: Int, _ to: Int) -> Int {
        guard to > from else { return 0 }
        let days = to - from
        var minutes = days / 7 * weekTotals.reduce(0, +)
        for offset in 0..<(days % 7) { minutes += weekTotals[Self.weekday(from + offset)] }
        let lower = Self.firstIndex(exceptionDays, notBelow: from), upper = Self.firstIndex(exceptionDays, notBelow: to)
        return minutes + exceptionAdjustments[upper] - exceptionAdjustments[lower]
    }

    /// 1 January 1970 was a Thursday; Sunday is 0.
    static func weekday(_ day: Int) -> Int { ((day + 4) % 7 + 7) % 7 }

    static func total(_ periods: [Range<Int>]) -> Int { periods.reduce(0) { $0 + $1.count } }

    static func firstIndex(_ sorted: [Int], notBelow value: Int) -> Int {
        var low = 0, high = sorted.count
        while low < high {
            let mid = (low + high) / 2
            if sorted[mid] < value { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// `s|08:00|f|16:00`; a finish at or before the start (`00:00`, or `24:00`) runs to midnight.
    static func period(_ node: Node) -> Range<Int>? {
        guard let s = node.params["s"].flatMap(minutes), let f = node.params["f"].flatMap(minutes) else { return nil }
        let finish = f <= s ? 1440 : min(f, 1440)
        return s < finish ? s..<finish : nil
    }

    static func minutes(_ text: String) -> Int? {
        let parts = text.split(separator: ":")
        guard parts.count >= 2, let h = Int(parts[0]), let m = Int(parts[1]), h >= 0, h <= 24, m >= 0, m < 60 else { return nil }
        return h * 60 + m
    }
}

/// A node of P6's calendar description.
struct Node {
    var name: String
    var params: [String: String]
    var children: [Node]

    func first(named name: String) -> Node? {
        if self.name == name { return self }
        for child in children { if let found = child.first(named: name) { return found } }
        return nil
    }

    static func parse(_ text: String) -> Node? {
        var reader = Reader(bytes: Array(text.utf8))
        return reader.node(depth: 0)
    }

    struct Reader {
        let bytes: [UInt8]
        var i = 0

        mutating func skip() {
            while i < bytes.count, bytes[i] == 0x20 || bytes[i] == 0x09 || bytes[i] == 0x0A || bytes[i] == 0x0D
                    || bytes[i] == 0x7F { i += 1 }
        }

        mutating func expect(_ byte: UInt8) -> Bool {
            skip()
            guard i < bytes.count, bytes[i] == byte else { return false }
            i += 1
            return true
        }

        mutating func until(_ byte: UInt8) -> String? {
            let start = i
            while i < bytes.count, bytes[i] != byte { i += 1 }
            guard i < bytes.count else { return nil }
            return String(decoding: bytes[start..<i], as: UTF8.self)
        }

        /// `(0||name(params)(children))`; nil if it isn't one, or is nested deeper than any calendar is.
        mutating func node(depth: Int) -> Node? {
            guard depth < 32, expect(UInt8(ascii: "(")), let head = until(UInt8(ascii: "(")) else { return nil }
            i += 1
            let name = head.components(separatedBy: "||").last?.trimmingCharacters(in: .whitespaces) ?? head
            guard let rawParams = until(UInt8(ascii: ")")) else { return nil }
            i += 1
            var params: [String: String] = [:]
            let parts = rawParams.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            for pair in stride(from: 0, to: parts.count - 1, by: 2) {
                params[parts[pair].trimmingCharacters(in: .whitespaces)] = parts[pair + 1].trimmingCharacters(in: .whitespaces)
            }
            guard expect(UInt8(ascii: "(")) else { return nil }
            var children: [Node] = []
            while true {
                skip()
                guard i < bytes.count else { return nil }
                if bytes[i] == UInt8(ascii: ")") { i += 1; break }
                guard let child = node(depth: depth + 1) else { return nil }
                children.append(child)
            }
            guard expect(UInt8(ascii: ")")) else { return nil }
            return Node(name: name, params: params, children: children)
        }
    }
}
