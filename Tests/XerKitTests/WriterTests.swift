import Foundation
import Testing
@testable import XerKit

@Suite struct WriterTests {
    @Test func anUntouchedExportIsWrittenBackExactly() throws {
        var bytes = Array(Make.xer([
            ("PROJECT", ["proj_id", "proj_short_name"], [["1", "A"]]),
            ("TASKMEMO", ["memo_id", "task_memo"], [["1", "first line\r\nsecond line"]]),
        ]).utf8)
        bytes[bytes.firstIndex(of: UInt8(ascii: "A"))!] = 0xA3   // a Windows-1252 £, which must survive untouched
        let file = try XerFile(bytes: bytes)
        #expect(Array(XerWriter(file).data()) == bytes)
    }

    @Test func unixLineEndsKept() throws {
        let bytes = Array(Make.xer([("PROJECT", ["proj_id"], [["1"]])], lineEnd: "\n").utf8)
        #expect(Array(XerWriter(try XerFile(bytes: bytes)).data()) == bytes)
        #expect(Array(XerWriter(try XerFile(bytes: bytes.dropLast())).data()) == Array(bytes.dropLast()))
    }

    /// Empty lines between tables, as some tools write them (P6 doesn't), are kept.
    @Test func emptyLinesKept() throws {
        let text = Make.xer([("PROJECT", ["proj_id"], [["1"]]), ("TASK", ["task_id"], [["2"]])])
            .replacingOccurrences(of: "\r\n%T", with: "\r\n\r\n%T")
        let bytes = Array(text.utf8)
        #expect(Array(XerWriter(try XerFile(bytes: bytes)).data()) == bytes)
        #expect(try XerFile(bytes: bytes).rows("TASK").count == 1)
    }

    @Test func tablesReplacedAddedAndRemoved() throws {
        let file = try XerFile(data: Data(Make.xer([
            ("PROJECT", ["proj_id", "proj_short_name"], [["1", "A"]]),
            ("TASK", ["task_id", "task_code", "task_name"], [["7", "A100", "Pour"]]),
            ("RSRC", ["rsrc_id"], [["1"]]),
        ]).utf8))
        var writer = XerWriter(file)
        var rows = try #require(file[table: "TASK"]).textRows
        rows[0][2] = "Pour slab – level 2 £5\tnow"
        writer.setTable("TASK", fields: file[table: "TASK"]!.fields, rows: rows)
        writer.setTable("TASKPRED", fields: ["task_pred_id", "task_id", "pred_task_id"], rows: [["1", "7", "6"]])
        writer.removeTable("RSRC")
        let written = writer.data()
        #expect(written.contains(0x96) && written.contains(0xA3))   // the en dash and £ in Windows-1252
        let back = try XerFile(data: written)
        #expect(back.tableNames == ["PROJECT", "TASK", "TASKPRED"])
        #expect(back[table: "TASK"]?[0]["task_name"] == "Pour slab – level 2 £5 now")
        #expect(back[table: "TASKPRED"]?[0]["pred_task_id"] == "6")
        #expect(back.version == "16.2")
    }

    @Test func aNewExportReadsAsASchedule() throws {
        var writer = XerWriter(exportDate: "2026-12-02")
        writer.setTable("PROJECT", fields: ["proj_id", "proj_short_name", "last_recalc_date"], rows: [["1", "NEW", "2026-12-01 00:00"]])
        writer.setTable("TASK", fields: ["task_id", "proj_id", "task_code", "task_name"], rows: [["1", "1", "A", "Ω test"]])
        let schedule = try Schedule(XerFile(data: writer.data(encoding: .utf8)))
        #expect(schedule.version == "19.12" && schedule.exportDate == "2026-12-02")
        #expect(schedule.projects[0].activities[0].name == "Ω test")
        // Windows-1252 has no Ω.
        #expect(try Schedule(XerFile(data: writer.data())).projects[0].activities[0].name == "? test")
    }
}
