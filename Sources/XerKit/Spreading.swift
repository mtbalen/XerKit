import Foundation

/// The periods units and costs are spread into.
public enum SpreadPeriod: Sendable, Hashable {
    case day
    /// Weeks starting on Monday.
    case week
    case month

    /// The first day of the period a day falls in, as days since 1970.
    func start(of day: Int) -> Int {
        switch self {
        case .day: return day
        case .week: return day - (WorkPattern.weekday(day) + 6) % 7
        case .month:
            let (year, month, _) = XerDate.civil(day)
            return XerDate.days(year: year, month: month, day: 1)
        }
    }
}

/// Units and cost falling in one period.
public struct SpreadAmount: Sendable, Hashable, Codable {
    /// Midnight at the start of the period.
    public let periodStart: XerDate
    public var actualUnits: Double
    public var remainingUnits: Double
    public var actualCost: Double
    public var remainingCost: Double

    public var units: Double { actualUnits + remainingUnits }
    public var cost: Double { actualCost + remainingCost }
}

extension ResourceCurve {
    /// The share of the units used by a fraction of the way through the duration (0 to 1). P6 gives the curve as 21
    /// points at every 5%; they're taken as the rate of use at those points, joined by straight lines, so this is
    /// close to how P6 spreads but not computed the way P6 computes it.
    public func cumulative(_ fraction: Double) -> Double {
        guard percentages.count == 21 else { return fraction }
        let f = min(max(fraction, 0), 1)
        var total = 0.0, before = 0.0
        for i in 0..<20 {
            let area = 0.05 * (percentages[i] + percentages[i + 1]) / 2
            let x0 = Double(i) * 0.05
            if f > x0 {
                let width = min(f - x0, 0.05)
                let rate = percentages[i] + (percentages[i + 1] - percentages[i]) * width / 0.05
                before += width * (percentages[i] + rate) / 2
            }
            total += area
        }
        return total > 0 ? before / total : f
    }
}

extension WorkPattern {
    /// Working minutes on one day (days since 1970) between two moments.
    func minutes(onDay day: Int, from start: XerDate, to end: XerDate) -> Int {
        let from = max(start.minutes - day * 1440, 0), to = min(end.minutes - day * 1440, 1440)
        guard to > from else { return 0 }
        return periods(onDay: day).reduce(0) { $0 + max(0, min($1.upperBound, to) - max($1.lowerBound, from)) }
    }
}

extension Project {
    /// The calendar an assignment is spread on: the resource's for a resource-dependent activity, else the
    /// activity's (as P6 schedules them).
    public func calendarID(for assignment: ResourceAssignment, of activity: Activity) -> String? {
        if activity.type == .resourceDependent, let id = assignment.resourceID.flatMap({ resources[$0]?.calendarID }) {
            return id
        }
        return activity.calendarID ?? defaultCalendarID
    }

    /// An assignment's units and cost by period: actuals evenly over the working time from its actual start to its
    /// actual finish (or the data date, while it's in progress), and the remaining units over the working time from
    /// its remaining start to its remaining finish, following its curve if it has one.
    public func spread(_ assignment: ResourceAssignment, of activity: Activity, by period: SpreadPeriod) -> [SpreadAmount] {
        var amounts: [Int: SpreadAmount] = [:]
        spread(assignment, of: activity, by: period, into: &amounts)
        return amounts.keys.sorted().map { amounts[$0]! }
    }

    /// The units and cost of a resource (by Resource ID, or "role" and a Role ID: `ResourceAssignment.key`), or of
    /// every resource if none is given, across the project by period.
    public func resourceProfile(_ key: String? = nil, by period: SpreadPeriod) -> [SpreadAmount] {
        var amounts: [Int: SpreadAmount] = [:]
        for activity in activities {
            for assignment in activity.assignments where key == nil || assignment.key == key {
                spread(assignment, of: activity, by: period, into: &amounts)
            }
        }
        return amounts.keys.sorted().map { amounts[$0]! }
    }

    func spread(_ assignment: ResourceAssignment, of activity: Activity, by period: SpreadPeriod,
                into amounts: inout [Int: SpreadAmount]) {
        let pattern = calendarID(for: assignment, of: activity).flatMap { calendars[$0]?.pattern }
        let curve = assignment.curveID.flatMap { curves[$0] }

        func add(_ day: Int, units: Double, cost: Double, actual: Bool) {
            let key = period.start(of: day)
            var amount = amounts[key] ?? SpreadAmount(periodStart: XerDate(minutes: key * 1440), actualUnits: 0,
                                                      remainingUnits: 0, actualCost: 0, remainingCost: 0)
            if actual {
                amount.actualUnits += units
                amount.actualCost += cost
            } else {
                amount.remainingUnits += units
                amount.remainingCost += cost
            }
            amounts[key] = amount
        }

        func portion(units: Double, cost: Double, from: XerDate?, to: XerDate?, curve: ResourceCurve?, actual: Bool) {
            guard units != 0 || cost != 0, let from else { return }
            let to = max(to ?? from, from)
            let total = pattern.map { $0.workingMinutes(from: from, to: to) } ?? (to.minutes - from.minutes)
            // A milestone, or work with no working time between its dates: all of it when it starts.
            guard total > 0 else { add(from.dayNumber, units: units, cost: cost, actual: actual); return }
            var done = 0
            var reached = 0.0
            for day in from.dayNumber...to.dayNumber {
                let minutes = pattern.map { $0.minutes(onDay: day, from: from, to: to) }
                    ?? (min(to.minutes, (day + 1) * 1440) - max(from.minutes, day * 1440))
                guard minutes > 0 else { continue }
                done += minutes
                let fraction = Double(done) / Double(total)
                let share = (curve?.cumulative(fraction) ?? fraction) - reached
                reached += share
                add(day, units: units * share, cost: cost * share, actual: actual)
            }
        }

        let actualEnd = assignment.actualFinish ?? dataDate ?? assignment.actualStart
        portion(units: assignment.actualUnits, cost: assignment.actualCost,
                from: assignment.actualStart ?? activity.actualStart ?? dataDate, to: actualEnd, curve: nil, actual: true)
        let remainingFrom = assignment.remainingStart ?? (assignment.actualStart == nil ? assignment.start : nil) ?? dataDate
        portion(units: assignment.remainingUnits, cost: assignment.remainingCost, from: remainingFrom,
                to: assignment.remainingFinish ?? assignment.finish, curve: curve, actual: false)
    }
}
