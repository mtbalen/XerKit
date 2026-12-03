import Foundation
import Testing
@testable import XerKit

@Suite struct SpreadingTests {
    static let fields = ["taskrsrc_id", "task_id", "proj_id", "rsrc_id", "curv_id", "act_reg_qty", "remain_qty",
                         "act_reg_cost", "remain_cost", "act_start_date", "act_end_date", "restart_date", "reend_date",
                         "target_start_date", "target_end_date", "cost_per_qty", "rate_type", "cost_per_qty_source_type"]

    /// Activity A (Monday to Friday, or resource-dependent) with one assignment of CREW, which works seven days.
    func project(_ assignment: [String], type: String = "TT_Task", dataDate: String = "2021-10-31 00:00") throws -> Project {
        try Make.schedule(
            dataDate: dataDate,
            tasks: [.init(id: "1", code: "A", name: "a", type: type)],
            calendars: [["1", "Y", "Standard", "", "8", "40", Make.calendar()],
                        ["2", "N", "Seven day", "", "8", "56", Make.calendar(weekends: true)]],
            extra: [
                ("RSRC", ["rsrc_id", "rsrc_short_name", "rsrc_name", "clndr_id"], [["5", "CREW", "Crew", "2"]]),
                ("RSRCRATE", ["rsrc_rate_id", "rsrc_id", "start_date", "cost_per_qty", "cost_per_qty2", "max_qty_per_hr"],
                 [["1", "5", "2021-01-01 00:00", "50", "75", "1"], ["2", "5", "2022-01-01 00:00", "55", "80", "1"]]),
                ("ROLES", ["role_id", "role_short_name", "role_name"], [["9", "ENG", "Engineer"]]),
                ("ROLERATE", ["role_rate_id", "role_id", "cost_per_qty"], [["1", "9", "90"]]),
                ("RSRCCURVDATA", ["curv_id", "curv_name"] + (0...20).map { "pct_usage_\($0)" },
                 [["3", "Front loaded"] + (0...20).map { String(20 - $0) }]),
                ("TASKRSRC", Self.fields, [["1", "1", "100", "5"] + assignment]),
            ]).projects[0]
    }

    func spread(_ project: Project, by period: SpreadPeriod) -> [(String, Double, Double)] {
        let a = project.activities[0]
        return project.spread(a.assignments[0], of: a, by: period).map { ($0.periodStart.dayText, $0.units, $0.cost) }
    }

    @Test func evenlyOverWorkingDays() throws {
        // 40 units, Thursday 4 Nov to Wednesday 10 Nov: five working days, the weekend skipped.
        let p = try project(["", "0", "40", "0", "2000", "", "", "2021-11-04 08:00", "2021-11-10 16:00", "", "", "50", "COST_PER_QTY", "ST_Rsrc"])
        #expect(spread(p, by: .day).map(\.0) == ["4 Nov 2021", "5 Nov 2021", "8 Nov 2021", "9 Nov 2021", "10 Nov 2021"])
        #expect(spread(p, by: .day).allSatisfy { abs($0.1 - 8) < 1e-9 && abs($0.2 - 400) < 1e-9 })
        #expect(spread(p, by: .week).map { "\($0.0) \(Format.number($0.1))" } == ["1 Nov 2021 16", "8 Nov 2021 24"])
        #expect(spread(p, by: .month).map { "\($0.0) \(Format.number($0.1))" } == ["1 Nov 2021 40"])
        let assignment = p.activities[0].assignments[0]
        #expect(assignment.pricePerUnit == 50 && assignment.rateType == "COST_PER_QTY" && assignment.rateSource == "ST_Rsrc")
    }

    @Test func actualsToTheDataDateThenWhatRemains() throws {
        // 16 units done Monday and Tuesday, 24 to do Wednesday to Friday.
        let p = try project(["", "16", "24", "800", "1200", "2021-11-01 08:00", "", "2021-11-03 08:00", "2021-11-05 16:00", "", "", "", "", ""],
                            dataDate: "2021-11-03 08:00")
        let days = p.spread(p.activities[0].assignments[0], of: p.activities[0], by: .day)
        #expect(days.map(\.actualUnits) == [8, 8, 0, 0, 0])
        #expect(days.map { Format.number($0.remainingUnits) } == ["0", "0", "8", "8", "8"])
        #expect(days.map(\.cost).reduce(0, +) == 2000)
    }

    @Test func aCurveLoadsTheFront() throws {
        let curve = ResourceCurve(id: "3", name: "Front loaded", percentages: (0...20).map { Double(20 - $0) })
        #expect(abs(curve.cumulative(0.5) - 0.75) < 1e-9)
        #expect(curve.cumulative(1) == 1 && curve.cumulative(0) == 0)
        #expect(ResourceCurve(id: "x", name: "flat", percentages: Array(repeating: 5, count: 21)).cumulative(0.3) == 0.3)
        // Two working days: the first takes three quarters.
        let p = try project(["3", "0", "40", "0", "0", "", "", "2021-11-01 08:00", "2021-11-02 16:00", "", "", "", "", ""])
        #expect(spread(p, by: .day).map { Format.number($0.1) } == ["30", "10"])
    }

    @Test func aResourceDependentActivityWorksTheResourcesDays() throws {
        // CREW works weekends: Friday to Monday is four days on its calendar, two on the activity's.
        let assignment = ["", "0", "32", "0", "0", "", "", "2021-11-05 08:00", "2021-11-08 16:00", "", "", "", "", ""]
        #expect(spread(try project(assignment, type: "TT_Rsrc"), by: .day).count == 4)
        #expect(spread(try project(assignment), by: .day).map { Format.number($0.1) } == ["16", "16"])
    }

    @Test func ratesAndProfiles() throws {
        let p = try project(["", "0", "40", "0", "2000", "", "", "2021-11-04 08:00", "2021-11-10 16:00", "", "", "50", "", ""])
        let crew = try #require(p.resources["5"])
        #expect(crew.price(on: XerDate("2021-11-04")!) == 50)
        #expect(crew.price(on: XerDate("2022-03-01")!, level: 2) == 80)
        #expect(crew.rates.first?.maxUnitsPerHour == 1)
        #expect(p.roles["9"]?.prices.first == 90)
        #expect(p.resourceProfile("CREW", by: .week).map(\.units) == p.resourceProfile(by: .week).map(\.units))
        #expect(p.resourceProfile("nobody", by: .week).isEmpty)
    }
}
