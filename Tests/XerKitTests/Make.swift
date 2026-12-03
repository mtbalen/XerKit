import Foundation
@testable import XerKit

/// P6 exports made in code, with only the tables and fields a test needs.
enum Make {
    /// An export's text: ERMHDR, then each table's %T, %F and %R lines, then %E.
    static func xer(_ tables: [(name: String, fields: [String], rows: [[String]])], lineEnd: String = "\r\n") -> String {
        var lines = ["ERMHDR\t16.2\t2021-11-10\tProject\tuser\tUser Name\tdbxDatabase\tProject Management\tGBP"]
        for table in tables {
            lines.append("%T\t\(table.name)")
            lines.append("%F\t" + table.fields.joined(separator: "\t"))
            for row in table.rows { lines.append("%R\t" + row.joined(separator: "\t")) }
        }
        lines.append("%E")
        return lines.joined(separator: lineEnd) + lineEnd
    }

    struct Task {
        var id: String
        var code: String
        var name: String
        var status = "TK_NotStart"
        var type = "TT_Task"
        var wbs = "10"
        var calendar = "1"
        var original: Double = 40
        var remaining: Double = 40
        var float: Double? = 80
        var actualStart = ""
        var actualFinish = ""
        var start = "2021-11-01 08:00"
        var finish = "2021-11-05 16:00"
        var constraint = ""
        var constraintDate = ""
        var longestPath = false
    }

    struct Link {
        var predecessor: String
        var successor: String
        var type = "PR_FS"
        var lag: Double = 0
    }

    /// A calendar's definition as P6 writes it, with its 0x7F line breaks: Monday to Friday, 08:00 to 16:00 (or the
    /// hours given), and the exceptions given as days off or as their own hours.
    static func calendar(hours: (String, String) = ("08:00", "16:00"), weekends: Bool = false,
                         exceptions: [(date: String, hours: (String, String)?)] = []) -> String {
        let br = "\u{7F}\u{7F}"
        var text = "(0||CalendarData()(\(br)  (0||DaysOfWeek()(\(br)"
        for day in 1...7 {
            if !weekends, day == 1 || day == 7 { text += "    (0||\(day)()())\(br)"; continue }
            text += "    (0||\(day)()(\(br)      (0||0(s|\(hours.0)|f|\(hours.1))())))\(br)"
        }
        text += "))\(br)  (0||VIEW(ShowTotal|Y)())\(br)  (0||Exceptions()(\(br)"
        for (i, exception) in exceptions.enumerated() {
            let serial = XerDate(exception.date)!.dayNumber + 25_569
            if let hours = exception.hours {
                text += "    (0||\(i)(d|\(serial))(\(br)      (0||0(s|\(hours.0)|f|\(hours.1))())))\(br)"
            } else {
                text += "    (0||\(i)(d|\(serial))())\(br)"
            }
        }
        return text + "))))"
    }

    /// A one-project export: the project "P1" named "Hospital", on an 8-hour calendar, with a WBS of one node.
    static func schedule(code: String = "P1", dataDate: String = "2021-10-31 00:00", finish: String = "2022-06-30 16:00",
                         criticalPath: String = "CT_TotFloat", tasks: [Task], links: [Link] = [],
                         calendars: [[String]] = [["1", "Y", "Standard 5 day", "", "8", "40", calendar()]],
                         extra: [(name: String, fields: [String], rows: [[String]])] = []) throws -> Schedule {
        try Schedule(file(code: code, dataDate: dataDate, finish: finish, criticalPath: criticalPath, tasks: tasks,
                          links: links, calendars: calendars, extra: extra))
    }

    /// The same export, as a file.
    static func file(code: String = "P1", dataDate: String = "2021-10-31 00:00", finish: String = "2022-06-30 16:00",
                     criticalPath: String = "CT_TotFloat", tasks: [Task], links: [Link] = [],
                     calendars: [[String]] = [["1", "Y", "Standard 5 day", "", "8", "40", calendar()]],
                     extra: [(name: String, fields: [String], rows: [[String]])] = []) throws -> XerFile {
        let text = xer(extra + [
            // An eighth column, if given, is the base calendar.
            ("CALENDAR", ["clndr_id", "default_flag", "clndr_name", "proj_id", "day_hr_cnt", "week_hr_cnt", "clndr_data",
                          "base_clndr_id"],
             calendars.map { $0.count < 8 ? $0 + [""] : $0 }),
            ("PROJECT", ["proj_id", "proj_short_name", "clndr_id", "critical_path_type", "critical_drtn_hr_cnt",
                         "last_recalc_date", "plan_start_date", "scd_end_date", "export_flag"],
             [["100", code, "1", criticalPath, "0", dataDate, "2021-01-04 08:00", finish, "Y"]]),
            ("PROJWBS", ["wbs_id", "proj_id", "seq_num", "proj_node_flag", "wbs_short_name", "wbs_name", "parent_wbs_id"],
             [["1", "100", "0", "Y", code, "Hospital", ""], ["10", "100", "1", "N", "BLD", "Building", "1"],
              ["11", "100", "2", "N", "MEP", "Services", "10"]]),
            ("TASK", ["task_id", "proj_id", "wbs_id", "clndr_id", "task_type", "status_code", "task_code", "task_name",
                      "total_float_hr_cnt", "remain_drtn_hr_cnt", "target_drtn_hr_cnt", "act_start_date",
                      "act_end_date", "early_start_date", "early_end_date", "cstr_type", "cstr_date",
                      "driving_path_flag"],
             tasks.map { t in
                 [t.id, "100", t.wbs, t.calendar, t.type, t.status, t.code, t.name, t.float.map { String($0) } ?? "",
                  String(t.remaining), String(t.original), t.actualStart, t.actualFinish, t.start, t.finish,
                  t.constraint, t.constraintDate, t.longestPath ? "Y" : "N"]
             }),
            ("TASKPRED", ["task_pred_id", "task_id", "pred_task_id", "proj_id", "pred_proj_id", "pred_type", "lag_hr_cnt"],
             links.enumerated().map { i, link in
                 let id = { (code: String) in tasks.first { $0.code == code }?.id ?? code }
                 return [String(i + 1), id(link.successor), id(link.predecessor), "100", "100", link.type, String(link.lag)]
             }),
        ])
        return try XerFile(data: Data(text.utf8))
    }
}
