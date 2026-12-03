import Foundation
import Testing
@testable import XerKit

func date(_ text: String) -> XerDate { XerDate(text)! }

@Suite struct WorkPatternTests {
    let pattern = WorkPattern(p6: Make.calendar(exceptions: [("2021-12-27", nil), ("2021-12-28", ("08:00", "12:00"))]))!

    @Test func readsTheWeekAndItsExceptions() {
        #expect(pattern.week[0].isEmpty && pattern.week[6].isEmpty)
        #expect(pattern.week[1] == [480..<960])
        #expect(pattern.periods(onDay: date("2021-12-27").dayNumber).isEmpty)
        #expect(pattern.periods(onDay: date("2021-12-28").dayNumber) == [480..<720])
        #expect(pattern.isWorkday(date("2021-12-29")))
        #expect(!pattern.isWorkday(date("2021-12-25")))
    }

    @Test func workingTimeBetweenMoments() {
        // Friday morning to Monday evening: two working days, the weekend between them not counted.
        #expect(pattern.workingMinutes(from: date("2021-10-29 08:00"), to: date("2021-11-01 16:00")) == 960)
        #expect(pattern.workingMinutes(from: date("2021-11-01 10:00"), to: date("2021-11-01 12:00")) == 120)
        #expect(pattern.workingMinutes(from: date("2021-11-01 17:00"), to: date("2021-11-02 09:00")) == 60)
        #expect(pattern.workingMinutes(from: date("2021-11-01 16:00"), to: date("2021-10-29 08:00")) == -960)
        // Christmas Eve to the 29th: the 27th off, the 28th a morning, the 29th a full day.
        #expect(pattern.workingMinutes(from: date("2021-12-24 16:00"), to: date("2021-12-29 16:00")) == 720)
    }

    @Test func longSpansAgreeWithCountingDayByDay() {
        let start = date("2020-01-01 00:00").dayNumber
        for (a, b) in [(0, 1000), (3, 4), (17, 400), (360, 367), (2, 729)] {
            var minutes = 0
            for day in (start + a)..<(start + b) { minutes += pattern.periods(onDay: day).reduce(0) { $0 + $1.count } }
            #expect(pattern.workingMinutes(from: XerDate(minutes: (start + a) * 1440),
                                           to: XerDate(minutes: (start + b) * 1440)) == minutes)
        }
    }

    @Test func aShiftToMidnight() {
        let nights = WorkPattern(p6: Make.calendar(hours: ("22:00", "00:00")))!
        #expect(nights.week[2] == [1320..<1440])
        #expect(nights.workingMinutes(from: date("2021-11-01 00:00"), to: date("2021-11-03 00:00")) == 240)
    }

    @Test func unreadableDefinitions() {
        #expect(WorkPattern(p6: "") == nil)
        #expect(WorkPattern(p6: "(0||1()())") == nil)
        #expect(WorkPattern(p6: "(0||CalendarData()((0||DaysOfWeek()(") == nil)
    }

    @Test func datesMoveInWorkingDaysInTheDiff() throws {
        let tasks: [Make.Task] = [.init(id: "1", code: "A", name: "a", start: "2021-11-01 08:00", finish: "2021-11-05 16:00")]
        var moved = tasks
        moved[0].finish = "2021-11-12 16:00"
        let a = try Make.schedule(tasks: tasks).projects[0]
        let b = try Make.schedule(dataDate: "2021-11-30 00:00", tasks: moved).projects[0]
        let d = ProgrammeDiff(old: a, new: b)
        #expect(d.activitiesChanged[0].finishMoveDays == 7)
        #expect(d.activitiesChanged[0].finishMoveWorkingDays == 5)
        #expect(d.activitiesChanged[0].changes[0].workingDays == 5)
        #expect(d.dataDateMoveWorkingDays == 21)
        #expect(d.markdown().contains("Finish 5 Nov 2021 → 12 Nov 2021 (+7d, +5wd)"))
    }
}

@Suite struct CodeAndResourceTests {
    static let codes: [(name: String, fields: [String], rows: [[String]])] = [
        ("ACTVTYPE", ["actv_code_type_id", "actv_code_type", "actv_code_type_scope", "proj_id"],
         [["1", "Area", "AS_Global", ""], ["2", "Phase", "AS_Project", "100"], ["3", "Other", "AS_Project", "999"]]),
        ("ACTVCODE", ["actv_code_id", "actv_code_type_id", "short_name", "actv_code_name", "seq_num"],
         [["11", "1", "L1", "Level 1", "1"], ["12", "1", "L2", "Level 2", "2"], ["21", "2", "P1", "P1", "1"]]),
    ]
    static let resources: (name: String, fields: [String], rows: [[String]]) =
        ("RSRC", ["rsrc_id", "rsrc_short_name", "rsrc_name", "rsrc_type"],
         [["5", "CARP", "Carpenters", "RT_Labor"], ["6", "CRANE", "Tower crane", "RT_Equip"]])
    static let assignmentFields = ["taskrsrc_id", "task_id", "proj_id", "rsrc_id", "target_qty", "act_reg_qty",
                                   "act_ot_qty", "remain_qty", "target_cost", "act_reg_cost", "act_ot_cost", "remain_cost"]
    static let tasks: [Make.Task] = [.init(id: "1", code: "A", name: "a"), .init(id: "2", code: "B", name: "b")]

    func schedule(area: String, carpenters: [String], dataDate: String = "2021-10-31 00:00") throws -> Project {
        try Make.schedule(dataDate: dataDate, tasks: Self.tasks, extra: Self.codes + [
            ("TASKACTV", ["task_id", "actv_code_type_id", "actv_code_id", "proj_id"],
             [["1", "1", area, "100"], ["1", "2", "21", "100"]]),
            Self.resources,
            ("TASKRSRC", Self.assignmentFields,
             [["1", "1", "100", "5"] + carpenters, ["2", "2", "100", "6", "40", "0", "0", "40", "1000", "0", "0", "1000"]]),
        ]).projects[0]
    }

    @Test func activityCodesAndAssignmentsRead() throws {
        let project = try schedule(area: "11", carpenters: ["80", "30", "2", "50", "2000", "750", "75", "1250"])
        let a = try #require(project.activity(code: "A"))
        #expect(a.codes["Area"] == ActivityCodeValue(type: "Area", value: "L1", description: "Level 1"))
        #expect(a.codes["Phase"]?.value == "P1")
        #expect(project.activityCodeTypes.map(\.name) == ["Area", "Phase"])
        #expect(project.activityCodeTypes[0].values.map(\.value) == ["L1", "L2"])
        let carpenters = try #require(a.assignments.first)
        #expect(carpenters.resourceCode == "CARP" && carpenters.budgetedUnits == 80)
        #expect(carpenters.unitsAtCompletion == 82 && carpenters.costAtCompletion == 2075)
        #expect(project.resources["6"]?.name == "Tower crane")
    }

    @Test func codesAndUnitsChangedInTheDiff() throws {
        let old = try schedule(area: "11", carpenters: ["80", "30", "0", "50", "2000", "750", "0", "1250"])
        let new = try schedule(area: "12", carpenters: ["80", "60", "0", "60", "2000", "1500", "0", "1500"],
                               dataDate: "2021-11-30 00:00")
        let d = ProgrammeDiff(old: old, new: new)
        let a = try #require(d.activitiesChanged.first { $0.code == "A" })
        #expect(a.changes.map(\.field) == [.activityCode, .resource])
        #expect(a.changes[0].detail == "Area" && a.changes[0].old == "L1 (Level 1)" && a.changes[0].new == "L2 (Level 2)")
        #expect(a.changes[1].detail == "CARP" && a.changes[1].old == "80" && a.changes[1].new == "120" && a.changes[1].units == 40)
        #expect(d.resourcesChanged.map(\.code) == ["CARP"])
        #expect(d.resourcesChanged[0].oldCost == 2000 && d.resourcesChanged[0].newCost == 3000)
        let markdown = d.markdown()
        #expect(markdown.contains("Activity code Area L1 (Level 1) → L2 (Level 2)"))
        #expect(markdown.contains("Resource units CARP 80 → 120 (+40)"))
        #expect(markdown.contains("| CARP | Carpenters | 80 | 120 | +40 | 2000 | 3000 |"))
    }
}

@Suite struct BaselineTests {
    @Test func aBaselineExportedWithItsProject() throws {
        let text = Make.xer([
            ("CALENDAR", ["clndr_id", "clndr_name", "day_hr_cnt", "clndr_data"], [["1", "Standard", "8", Make.calendar()]]),
            ("PROJECT", ["proj_id", "proj_short_name", "clndr_id", "project_flag", "orig_proj_id", "sum_base_proj_id",
                         "export_flag"],
             [["100", "P1", "1", "Y", "", "200", "Y"], ["200", "P1-BL0", "1", "N", "100", "", "Y"],
              ["300", "P1-BL1", "1", "N", "100", "", "Y"]]),
            ("TASK", ["task_id", "proj_id", "clndr_id", "task_code", "task_name", "status_code", "early_start_date",
                      "early_end_date"],
             [["1", "100", "1", "A", "a", "TK_NotStart", "2021-11-01 08:00", "2021-11-12 16:00"],
              ["2", "200", "1", "A", "a", "TK_NotStart", "2021-11-01 08:00", "2021-11-05 16:00"],
              ["3", "300", "1", "A", "a", "TK_NotStart", "2021-10-25 08:00", "2021-11-19 16:00"]]),
        ])
        let schedule = try Schedule(XerFile(data: Data(text.utf8)))
        #expect(schedule.projects.map(\.code) == ["P1"])
        #expect(schedule.baselines.map(\.code) == ["P1-BL0", "P1-BL1"])
        let project = schedule.projects[0]
        // The project names its baseline; that one is used, not the latest.
        let baseline = try #require(schedule.baseline(of: project))
        #expect(baseline.code == "P1-BL0")
        let variance = try #require(project.variance(against: baseline).first)
        #expect(variance.startDays == 0 && variance.finishDays == 7 && variance.finishWorkingDays == 5)
        // A baseline is a programme like any other, so it can be compared in full too.
        #expect(ProgrammeDiff(old: baseline, new: project).activitiesChanged.map(\.code) == ["A"])
    }
}

@Suite struct UserFieldRoleCurveTests {
    static let fields = ["taskrsrc_id", "task_id", "proj_id", "rsrc_id", "role_id", "curv_id", "target_qty",
                         "remain_qty", "reend_date"]

    /// Activity A (on the Monday-to-Friday calendar) with a crane on a seven-day calendar, a carpenter in a role, and
    /// an engineer role with no resource; user-defined fields on A, on the project and on the WBS.
    func project(note: String, quantity: String, carpenterRole: String, curve: String, craneFinish: String,
                 dataDate: String = "2021-10-31 00:00", finish: String = "2021-11-05 16:00") throws -> (Schedule, Project) {
        let schedule = try Make.schedule(
            dataDate: dataDate,
            tasks: [.init(id: "1", code: "A", name: "a", start: "2021-11-01 08:00", finish: finish)],
            calendars: [["1", "Y", "Standard", "", "8", "40", Make.calendar()],
                        ["2", "N", "Seven day", "", "8", "56", Make.calendar(weekends: true)]],
            extra: [
                ("UDFTYPE", ["udf_type_id", "table_name", "udf_type_name", "udf_type_label", "logical_data_type"],
                 [["1", "TASK", "user_text_1", "Note", "FT_TEXT"], ["2", "TASK", "user_number_1", "Quantity", "FT_FLOAT_2_DECIMALS"],
                  ["3", "TASK", "user_end_date_1", "Contract date", "FT_END_DATE"], ["4", "TASK", "user_code_1", "Zone", "FT_CODE"],
                  ["5", "PROJECT", "user_text_2", "Contract", "FT_TEXT"], ["6", "PROJWBS", "user_text_3", "Package", "FT_TEXT"],
                  ["7", "TASKRSRC", "user_text_4", "Gang", "FT_TEXT"]]),
                ("UDFCODE", ["udf_code_id", "udf_type_id", "short_name", "udf_code_name"], [["40", "4", "Z1", "Zone 1"]]),
                ("UDFVALUE", ["udf_type_id", "fk_id", "proj_id", "udf_date", "udf_number", "udf_text", "udf_code_id"],
                 [["1", "1", "100", "", "", note, ""], ["2", "1", "100", "", quantity, "", ""],
                  ["3", "1", "100", "2022-03-31 17:00", "", "", ""], ["4", "1", "100", "", "", "", "40"],
                  ["5", "100", "100", "", "", "JCT DB 2016", ""], ["6", "10", "", "", "", "Frame", ""],
                  ["7", "71", "100", "", "", "Gang 3", ""]]),
                ("ROLES", ["role_id", "role_short_name", "role_name"], [["8", "CARP", "Carpenter"], ["9", "ENG", "Engineer"]]),
                ("RSRCCURVDATA", ["curv_id", "curv_name", "default_flag"] + (0...20).map { "pct_usage_\($0)" },
                 [["3", "Bell shaped", "N"] + (0...20).map { String(min($0, 20 - $0)) }, ["4", "Front loaded", "N"] + (0...20).map { String(20 - $0) }]),
                ("RSRC", ["rsrc_id", "rsrc_short_name", "rsrc_name", "rsrc_type", "clndr_id"],
                 [["5", "CRANE", "Tower crane", "RT_Equip", "2"], ["6", "JOE", "Joe Carpenter", "RT_Labor", "1"]]),
                ("TASKRSRC", Self.fields,
                 [["71", "1", "100", "5", "", "", "40", "40", craneFinish],
                  ["72", "1", "100", "6", carpenterRole, curve, "40", "40", finish],
                  ["73", "1", "100", "", "9", "", "16", "16", finish]]),
            ])
        return (schedule, schedule.projects[0])
    }

    @Test func userFieldsOfEveryKind() throws {
        let (schedule, project) = try project(note: "Steel – late", quantity: "12.5", carpenterRole: "8", curve: "3",
                                              craneFinish: "2021-11-05 16:00")
        let a = try #require(project.activity(code: "A"))
        #expect(a.userFields["Note"] == .text("Steel – late"))
        #expect(a.userFields["Quantity"] == .number(12.5))
        #expect(a.userFields["Contract date"] == .date(date("2022-03-31 17:00")))
        #expect(a.userFields["Zone"] == .code("Z1"))
        #expect(project.userFields["Contract"] == .text("JCT DB 2016"))
        #expect(schedule.userFields(of: "PROJWBS", id: "10")["Package"] == .text("Frame"))
        #expect(schedule.userFieldTypes.count == 7)
        #expect(a.assignments.first { $0.id == "71" }?.userFields["Gang"] == .text("Gang 3"))
    }

    @Test func rolesCurvesAndResourceCalendars() throws {
        let (schedule, project) = try project(note: "", quantity: "1", carpenterRole: "8", curve: "3",
                                              craneFinish: "2021-11-05 16:00")
        let a = try #require(project.activity(code: "A"))
        #expect(a.assignments.map(\.key) == ["CRANE", "JOE", "role ENG"])
        let joe = try #require(a.assignments.first { $0.key == "JOE" })
        #expect(joe.roleCode == "CARP" && joe.curveName == "Bell shaped")
        #expect(schedule.curves["3"]?.percentages.count == 21 && schedule.curves["3"]?.percentages[10] == 10)
        #expect(project.resources["5"]?.calendarID == "2")
        #expect(project.roles["9"]?.name == "Engineer")
    }

    @Test func theDiffFindsThemChanged() throws {
        let (_, old) = try project(note: "Steel", quantity: "12.5", carpenterRole: "8", curve: "3",
                                   craneFinish: "2021-11-05 16:00")
        // The activity's finish stays; the crane (on its seven-day calendar) runs on over the weekend to Monday.
        let (_, new) = try project(note: "Steel late", quantity: "15", carpenterRole: "9", curve: "4",
                                   craneFinish: "2021-11-08 16:00", dataDate: "2021-11-30 00:00")
        let d = ProgrammeDiff(old: old, new: new)
        let a = try #require(d.activitiesChanged.first)
        #expect(a.changes.map(\.field) == [.userField, .userField, .resourceFinish, .resourceRole, .resourceCurve])
        #expect(a.changes[0].detail == "Note" && a.changes[0].new == "Steel late")
        #expect(a.changes[1].detail == "Quantity" && a.changes[1].old == "12.5" && a.changes[1].new == "15")
        let crane = a.changes[2]
        #expect(crane.detail == "CRANE" && crane.days == 3 && crane.workingDays == 3)
        #expect(a.changes[3].old == "CARP" && a.changes[3].new == "ENG")
        #expect(a.changes[4].old == "Bell shaped" && a.changes[4].new == "Front loaded")
        let markdown = d.markdown()
        #expect(markdown.contains("Resource finish CRANE 5 Nov 2021 → 8 Nov 2021 (+3d, +3wd)"))
        #expect(markdown.contains("User field Quantity 12.5 → 15"))
    }

    @Test func aRoleAssignedAloneIsComparedByItsRole() throws {
        let (_, old) = try project(note: "", quantity: "1", carpenterRole: "8", curve: "",
                                   craneFinish: "2021-11-05 16:00")
        let changed = try Make.schedule(
            dataDate: "2021-11-30 00:00",
            tasks: [.init(id: "1", code: "A", name: "a", start: "2021-11-01 08:00", finish: "2021-11-05 16:00")],
            extra: [("ROLES", ["role_id", "role_short_name", "role_name"], [["9", "ENG", "Engineer"]]),
                    ("TASKRSRC", Self.fields, [["73", "1", "100", "", "9", "", "24", "24", "2021-11-05 16:00"]])])
            .projects[0]
        let d = ProgrammeDiff(old: old, new: changed)
        let units = try #require(d.activitiesChanged.first?.changes.first { $0.detail == "role ENG" })
        #expect(units.old == "16" && units.new == "24")
        #expect(d.resourcesChanged.first { $0.code == "role ENG" }?.name == "Engineer")
    }
}
