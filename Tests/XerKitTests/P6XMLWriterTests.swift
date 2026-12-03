import Foundation
import Testing
@testable import XerKit

/// Writing P6 XML and reading it back.
@Suite struct P6XMLWriterTests {
    /// An export with something of every kind XerKit reads.
    static func file() throws -> XerFile {
        var a = Make.Task(id: "1", code: "A", name: "Piling & <rig>", status: "TK_Active", original: 40, remaining: 16,
                          actualStart: "2021-10-25 08:00", start: "2021-11-01 08:00", finish: "2021-11-02 16:00")
        a.constraint = "CS_MSOA"
        a.constraintDate = "2021-10-25 08:00"
        let records = try RecordsTests.file(note: "<p>Rig broke down</p>", expense: "1000", stepDone: "50",
                                            issueStatus: "ISS_Open", risk: true)
        var extra: [(name: String, fields: [String], rows: [[String]])] = records.tables
            .filter { !["CALENDAR", "PROJECT", "PROJWBS", "TASK", "TASKPRED"].contains($0.name) }
            .map { table in (table.name, table.fields, table.map { row in table.fields.map { row[$0] ?? "" } }) }
        let t0: (name: String, fields: [String], rows: [[String]]) =
            ("SCHEDOPTIONS", ["proj_id", "sched_calendar_on_relationship_lag", "sched_float_type", "sched_outer_depend_type",
                              "sched_open_critical_flag", "sched_retained_logic", "sched_progress_override",
                              "sched_lag_early_start_flag", "sched_use_expect_end_flag"],
             [["100", "rcal_Successor", "FT_Min", "SD_None", "Y", "Y", "N", "N", "Y"]])
        extra.append(t0)
        let t1: (name: String, fields: [String], rows: [[String]]) =
            ("UDFTYPE", ["udf_type_id", "table_name", "udf_type_name", "udf_type_label", "logical_data_type"],
             [["1", "TASK", "user_text_1", "Note", "FT_TEXT"], ["2", "TASK", "user_number_1", "Quantity", "FT_FLOAT_2_DECIMALS"],
              ["3", "TASK", "user_end_date_1", "Contract date", "FT_END_DATE"], ["4", "TASK", "user_code_1", "Zone", "FT_CODE"],
              ["5", "PROJECT", "user_text_2", "Contract", "FT_TEXT"], ["6", "PROJWBS", "user_text_3", "Package", "FT_TEXT"],
              ["7", "TASKRSRC", "user_text_4", "Gang", "FT_TEXT"]])
        extra.append(t1)
        let t2: (name: String, fields: [String], rows: [[String]]) =
            ("UDFCODE", ["udf_code_id", "udf_type_id", "short_name", "udf_code_name"], [["40", "4", "Z1", "Zone 1"]])
        extra.append(t2)
        let t3: (name: String, fields: [String], rows: [[String]]) =
            ("UDFVALUE", ["udf_type_id", "fk_id", "proj_id", "udf_date", "udf_number", "udf_text", "udf_code_id"],
             [["1", "1", "100", "", "", "Steel – late", ""], ["2", "1", "100", "", "12.5", "", ""],
              ["3", "1", "100", "2022-03-31 17:00", "", "", ""], ["4", "1", "100", "", "", "", "40"],
              ["5", "100", "100", "", "", "JCT DB 2016", ""], ["6", "10", "", "", "", "Frame", ""],
              ["7", "71", "100", "", "", "Gang 3", ""]])
        extra.append(t3)
        let t4: (name: String, fields: [String], rows: [[String]]) =
            ("ACTVTYPE", ["actv_code_type_id", "actv_code_type", "actv_code_type_scope", "proj_id"],
             [["50", "Area", "AS_Global", ""], ["60", "Trade", "AS_Project", "100"]])
        extra.append(t4)
        let t5: (name: String, fields: [String], rows: [[String]]) =
            ("ACTVCODE", ["actv_code_id", "actv_code_type_id", "short_name", "actv_code_name"],
             [["51", "50", "N", "North"], ["61", "60", "STL", "Steel"]])
        extra.append(t5)
        let t6: (name: String, fields: [String], rows: [[String]]) =
            ("TASKACTV", ["task_id", "actv_code_type_id", "actv_code_id", "proj_id"], [["1", "50", "51", "100"], ["2", "60", "61", "100"]])
        extra.append(t6)
        let t7: (name: String, fields: [String], rows: [[String]]) =
            ("ROLES", ["role_id", "role_short_name", "role_name"], [["8", "CARP", "Carpenter"], ["9", "ENG", "Engineer"]])
        extra.append(t7)
        let t8: (name: String, fields: [String], rows: [[String]]) =
            ("ROLERATE", ["role_rate_id", "role_id", "cost_per_qty"], [["1", "9", "90"]])
        extra.append(t8)
        let t9: (name: String, fields: [String], rows: [[String]]) =
            ("RSRCCURVDATA", ["curv_id", "curv_name", "default_flag"] + (0...20).map { "pct_usage_\($0)" },
             [["3", "Bell shaped", "N"] + (0...20).map { String(min($0, 20 - $0)) }])
        extra.append(t9)
        let t10: (name: String, fields: [String], rows: [[String]]) =
            ("RSRC", ["rsrc_id", "rsrc_short_name", "rsrc_name", "rsrc_type", "clndr_id"],
             [["5", "CRANE", "Tower crane", "RT_Equip", "2"], ["6", "JOE", "Joe Carpenter", "RT_Labor", "1"]])
        extra.append(t10)
        let t11: (name: String, fields: [String], rows: [[String]]) =
            ("RSRCRATE", ["rsrc_rate_id", "rsrc_id", "start_date", "cost_per_qty", "cost_per_qty2", "max_qty_per_hr"],
             [["1", "5", "2021-01-01 00:00", "50", "75", "1"], ["2", "5", "2022-01-01 00:00", "55", "80", "1"]])
        extra.append(t11)
        let t12: (name: String, fields: [String], rows: [[String]]) =
            ("TASKRSRC", ["taskrsrc_id", "task_id", "proj_id", "rsrc_id", "role_id", "curv_id", "target_qty", "act_reg_qty",
                          "remain_qty", "target_cost", "act_reg_cost", "remain_cost", "reend_date", "cost_per_qty",
                          "rate_type", "cost_per_qty_source_type"],
             [["71", "1", "100", "5", "", "", "40", "24", "16", "2000", "1200", "800", "2021-11-02 16:00", "50",
               "COST_PER_QTY", "ST_Rsrc"],
              ["72", "1", "100", "6", "8", "3", "40", "24", "16", "0", "0", "0", "2021-11-02 16:00", "", "", ""],
              ["73", "2", "100", "", "9", "", "16", "0", "16", "1440", "0", "1440", "2021-11-05 16:00", "90",
               "COST_PER_QTY", "ST_Role"]])
        extra.append(t12)
        let calendar = Make.calendar(exceptions: [("2021-12-27", nil), ("2021-12-28", ("08:00", "12:00"))])
        return try Make.file(tasks: [a, Make.Task(id: "2", code: "B", name: "Frame", start: "2021-11-03 08:00")],
                             links: [.init(predecessor: "A", successor: "B", type: "PR_SS", lag: 8)],
                             calendars: [["1", "Y", "Standard", "", "8", "40", calendar],
                                         ["2", "N", "Seven day", "", "8", "56", Make.calendar(weekends: true)],
                                         ["3", "N", "Inherits", "100", "8", "40", Make.calendar(), "1"]],
                             extra: extra)
    }

    @Test func readsBackAsTheSameProgramme() throws {
        let file = try Self.file()
        let xml = file.p6XML()
        let text = String(decoding: xml, as: UTF8.self)
        #expect(text.contains("<Name>Piling &amp; &lt;rig&gt;</Name>"))
        #expect(text.contains("<ComputeTotalFloatType>Smallest of Start Float and Finish Float</ComputeTotalFloatType>"))

        let before = try Schedule(file), after = try Schedule(XerFile(data: xml))
        let old = before.projects[0], new = try #require(after.projects.first)
        let diff = ProgrammeDiff(old: old, new: new)
        #expect(diff.activitiesAdded.isEmpty && diff.activitiesRemoved.isEmpty)
        #expect(diff.activitiesChanged.isEmpty, "\(diff.activitiesChanged.map { $0.changes.map(\.field) })")
        #expect(diff.relationshipsAdded.isEmpty && diff.relationshipsRemoved.isEmpty && diff.relationshipsChanged.isEmpty)
        #expect(diff.calendarsAdded.isEmpty && diff.calendarsRemoved.isEmpty && diff.calendarsChanged.isEmpty, "\(diff.calendarsChanged)")
        #expect(diff.resourcesChanged.isEmpty)
        #expect(diff.recordsAdded.isEmpty && diff.recordsRemoved.isEmpty && diff.recordsChanged.isEmpty)

        // What the diff doesn't look at, checked directly.
        #expect(new.schedulingOptions == old.schedulingOptions)
        #expect(new.schedulingOptions.floatType == .smallest && !new.schedulingOptions.useExternalDates)
        #expect(new.code == "P1" && new.dataDate == old.dataDate && new.scheduledFinish == old.scheduledFinish)
        #expect(new.wbsNotes.map(\.key) == old.wbsNotes.map(\.key))
        #expect(new.risks.first?.activityIDs == ["1"] && new.documents.count == 1 && new.issues.count == 1)
        let a = try #require(new.activity(code: "A")), oldA = try #require(old.activity(code: "A"))
        #expect(a.userFields == oldA.userFields && a.userFields["Zone"] == .code("Z1"))
        #expect(a.codes == oldA.codes && !a.codes.isEmpty)
        #expect(a.notes == oldA.notes && a.expenses == oldA.expenses)
        #expect(a.assignments.map(\.pricePerUnit) == oldA.assignments.map(\.pricePerUnit))
        #expect(a.assignments.map(\.rateSource) == oldA.assignments.map(\.rateSource))
        #expect(new.userFields["Contract"] == .text("JCT DB 2016"))
        #expect(after.userFields(of: "PROJWBS", id: "10")["Package"] == .text("Frame"))
        #expect(new.resources["5"]?.rates.map(\.prices) == old.resources["5"]?.rates.map(\.prices))
        #expect(new.roles["9"]?.prices.first == 90)
        #expect(after.curves["3"]?.percentages == before.curves["3"]?.percentages)
        #expect(new.calendars.mapValues(\.pattern) == old.calendars.mapValues(\.pattern))
        #expect(new.calendars["3"]?.baseCalendarID == "1" && new.calendars["3"]?.pattern?.exceptions.count == 2)
        #expect(new.activity(code: "B")?.steps == old.activity(code: "B")?.steps)
    }

    /// Spaces at either end of a name or code, progress override, and a risk's response all come back as they were.
    @Test func spacesOptionsAndRiskResponses() throws {
        let t0: (name: String, fields: [String], rows: [[String]]) =
            ("SCHEDOPTIONS", ["proj_id", "sched_calendar_on_relationship_lag", "sched_retained_logic", "sched_progress_override"],
             [["100", "rcal_Predecessor", "N", "Y"]])
        let t1: (name: String, fields: [String], rows: [[String]]) =
            ("PROJRISK", ["risk_id", "proj_id", "risk_code", "risk_name", "status_code", "response_type"],
             [["1", "100", "R1", "Supply", "RS_Open", "RP_Reduce"]])
        let file = try Make.file(tasks: [Make.Task(id: "1", code: " A1", name: " Piling ")], extra: [t0, t1])
        let back = try Schedule(XerFile(data: file.p6XML())).projects[0]
        #expect(back.activity(code: " A1")?.name == " Piling ")
        #expect(!back.schedulingOptions.retainedLogic && back.schedulingOptions.progressOverride)
        #expect(back.records.first { $0.kind == .risk }?.details["Response"] == "RP_Reduce")
    }

    @Test func aBaselineIsWrittenAsABaselineProject() throws {
        let file = try Self.file()
        var writer = XerWriter(file)
        let project = try #require(file.rows("PROJECT").first)
        let fields = project.table.fields + ["project_flag", "orig_proj_id", "sum_base_proj_id"]
        let row = fields.map { project[$0] ?? "" }
        var current = row, baseline = row
        current[fields.count - 1] = "200"
        baseline[0] = "200"
        baseline[1] = "P1-BL0"
        baseline[fields.count - 3] = "N"
        baseline[fields.count - 2] = "100"
        writer.setTable("PROJECT", fields: fields, rows: [current, baseline])
        let xml = String(decoding: try XerFile(data: writer.data()).p6XML(), as: UTF8.self)
        #expect(xml.contains("<BaselineProject>"))
        let schedule = try Schedule(XerFile(data: Data(xml.utf8)))
        #expect(schedule.projects.map(\.code) == ["P1"])
        #expect(schedule.baseline(of: schedule.projects[0])?.code == "P1-BL0")
    }
}
