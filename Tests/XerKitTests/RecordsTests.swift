import Foundation
import Testing
@testable import XerKit

/// Notebook entries, expenses, steps, issues, risks and documents.
@Suite struct RecordsTests {
    static let tasks = [Make.Task(id: "1", code: "A", name: "Piling"), Make.Task(id: "2", code: "B", name: "Frame")]

    static func schedule(note: String, expense: String, stepDone: String, issueStatus: String, risk: Bool,
                         dataDate: String = "2021-10-31 00:00") throws -> Schedule {
        try Schedule(file(note: note, expense: expense, stepDone: stepDone, issueStatus: issueStatus, risk: risk,
                          dataDate: dataDate))
    }

    static func file(note: String, expense: String, stepDone: String, issueStatus: String, risk: Bool,
                     dataDate: String = "2021-10-31 00:00", tasks: [Make.Task] = tasks,
                     links: [Make.Link] = []) throws -> XerFile {
        var extra: [(name: String, fields: [String], rows: [[String]])] = [
            ("MEMOTYPE", ["memo_type_id", "seq_num", "eps_flag", "proj_flag", "wbs_flag", "task_flag", "memo_type"],
             [["7", "1", "N", "N", "Y", "Y", "Delay notes"]]),
            ("TASKMEMO", ["memo_id", "task_id", "memo_type_id", "proj_id", "task_memo"],
             [["1", "1", "7", "100", note]]),
            ("WBSMEMO", ["wbs_memo_id", "proj_id", "memo_type_id", "wbs_id", "wbs_memo"],
             [["1", "100", "7", "11", "<p>Services held</p>"]]),
            ("COSTTYPE", ["cost_type_id", "seq_num", "cost_type"], [["3", "1", "Subcontract"]]),
            ("PROJCOST", ["cost_item_id", "acct_id", "pobs_id", "cost_type_id", "proj_id", "task_id", "cost_name",
                          "po_number", "vendor_name", "act_cost", "cost_per_qty", "remain_cost", "target_cost"],
             [["1", "", "", "3", "100", "1", "Piling rig", "", "Rigs Ltd", "500", "", expense, "1500"]]),
            ("TASKPROC", ["proc_id", "task_id", "proj_id", "seq_num", "proc_name", "complete_flag", "proc_wt",
                          "complete_pct", "proc_descr"],
             [["1", "2", "100", "1", "Erect", stepDone == "100" ? "Y" : "N", "2", stepDone, ""],
              ["2", "2", "100", "2", "Bolt up", "N", "1", "0", ""]]),
            ("PROJISSU", ["issue_id", "proj_id", "task_id", "issue_name", "status_code", "priority_type", "add_date",
                          "issue_notes"],
             [["1", "100", "2", "Late steel", issueStatus, "PT_High", "2021-10-20 00:00", "<b>Mill</b> delay &amp; transport"]]),
            ("DOCUMENT", ["doc_id", "proj_id", "doc_name", "doc_short_name", "version_name", "doc_date", "deliv_flag"],
             [["1", "100", "Steel drawings", "DWG-001", "C", "2021-10-01 00:00", "Y"]]),
            ("TASKDOC", ["taskdoc_id", "doc_id", "proj_id", "task_id", "wbs_id", "wp_flag"], [["1", "1", "100", "2", "", "Y"]]),
        ]
        if risk {
            extra += [
                ("RISKTYPE", ["risk_type_id", "seq_num", "risk_type", "parent_risk_type_id"], [["1", "1", "Ground", ""]]),
                ("PROJRISK", ["risk_id", "proj_id", "risk_code", "risk_name", "status_code", "risk_type_id", "risk_desc"],
                 [["1", "100", "R-01", "Obstructions", "RS_Open", "1", "Old foundations"]]),
                ("TASKRISK", ["task_id", "risk_id", "proj_id"], [["1", "1", "100"]]),
            ]
        }
        return try Make.file(dataDate: dataDate, tasks: tasks, links: links, extra: extra)
    }

    @Test func readEachKind() throws {
        let project = try Self.schedule(note: "<p>Rig broke down<br>two days</p>", expense: "1000", stepDone: "50",
                                        issueStatus: "ISS_Open", risk: true).projects[0]
        let a = project.activity(code: "A")!, b = project.activity(code: "B")!
        #expect(a.notes == [Note(topic: "Delay notes", html: "<p>Rig broke down<br>two days</p>")])
        #expect(a.notes.first?.text == "Rig broke down\ntwo days")
        #expect(a.expenses.first?.category == "Subcontract")
        #expect(a.expenses.first?.costAtCompletion == 1500)
        #expect(b.steps.map(\.name) == ["Erect", "Bolt up"])
        #expect(b.steps.first?.percentComplete == 50)
        let issue = project.issues.first
        #expect(issue?.status == "Open")
        #expect(issue?.details["Priority"] == "High")
        #expect(issue?.text == "Mill delay & transport")
        #expect(issue?.activityIDs == ["2"])
        #expect(project.risks.first?.key == "R-01")
        #expect(project.risks.first?.details["Category"] == "Ground")
        #expect(project.risks.first?.activityIDs == ["1"])
        #expect(project.documents.first?.details["Work product"] == "yes")
        #expect(project.wbsNotes.first?.key == "BLD.MEP Delay notes")
        #expect(project.wbsNotes.first?.text == "Services held")
    }

    @Test func comparedBetweenUpdates() throws {
        let old = try Self.schedule(note: "Rig broke down", expense: "1000", stepDone: "50", issueStatus: "ISS_Open",
                                    risk: false).projects[0]
        let new = try Self.schedule(note: "Rig broke down; replaced", expense: "2500", stepDone: "100",
                                    issueStatus: "ISS_Closed", risk: true, dataDate: "2021-11-30 00:00").projects[0]
        let diff = ProgrammeDiff(old: old, new: new)
        let a = diff.activitiesChanged.first { $0.code == "A" }
        #expect(a?.changes.contains { $0.field == .note && $0.new == "Rig broke down; replaced" } == true)
        let expense = a?.changes.first { $0.field == .expense }
        #expect(expense?.detail == "Piling rig")
        #expect(expense?.units == 1500)
        let step = diff.activitiesChanged.first { $0.code == "B" }?.changes.first { $0.field == .step }
        #expect(step?.old == "50%, weight 2")
        #expect(step?.new == "complete, weight 2")
        #expect(diff.recordsAdded.map(\.key) == ["R-01"])
        #expect(diff.recordsAdded.first?.activities == ["A"])
        #expect(diff.recordsChanged.first?.changes == ["Status: Open → Closed"])

        // Notes and expenses are edits; steps are progress.
        let summary = diff.summary()
        let edited = summary.edited.flatMap(\.changes).map(\.field)
        #expect(edited.contains(.note) && edited.contains(.expense) && !edited.contains(.step))
        let markdown = summary.markdown()
        #expect(markdown.contains("## Issues, risks, documents and WBS notes (2)"))
        #expect(markdown.contains("| Risk | R-01 | Added: Obstructions (Open); on A |"))
        #expect(markdown.contains("Note Delay notes \"Rig broke down\" → \"Rig broke down; replaced\""))
    }
}
