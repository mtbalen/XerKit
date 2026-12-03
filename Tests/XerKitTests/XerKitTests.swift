import Foundation
import Testing
@testable import XerKit

@Suite struct ReadingTests {
    @Test func tablesFieldsAndRows() throws {
        let file = try XerFile(data: Data(Make.xer([
            ("PROJECT", ["proj_id", "proj_short_name"], [["1", "A"], ["2", "B"]]),
            ("TASK", ["task_id", "task_code", "task_name"], [["7", "A100", "Pour slab"]]),
        ]).utf8))
        #expect(file.version == "16.2")
        #expect(file.exportDate == "2021-11-10")
        #expect(file.tableNames == ["PROJECT", "TASK"])
        #expect(file[table: "PROJECT"]?.count == 2)
        #expect(file[table: "PROJECT"]?[1]["proj_short_name"] == "B")
        #expect(file[table: "TASK"]?[0]["task_name"] == "Pour slab")
        #expect(file[table: "TASK"]?[0]["nothing"] == nil)
        #expect(file.rows("RSRC").isEmpty)
    }

    @Test func unixLineEndsAndTrailingFieldsLeftOff() throws {
        let file = try XerFile(data: Data(
            "ERMHDR\t19.12\t2022-01-01\n%T\tTASK\n%F\ta\tb\tc\n%R\t1\n%R\t2\t\tz\n%E\n".utf8))
        let rows = try #require(file[table: "TASK"])
        #expect(rows[0]["a"] == "1")
        #expect(rows[0]["c"] == nil)
        #expect(rows[1]["b"] == "")
        #expect(rows[1].value("b") == nil)
        #expect(rows[1]["c"] == "z")
    }

    @Test func windows1252AndUTF8() throws {
        // "£5 – Phase 2" in Windows-1252: £ is A3 and the en dash 96.
        var bytes = Array("ERMHDR\t16.2\t2021-11-10\r\n%T\tTASK\r\n%F\tname\r\n%R\t".utf8)
        bytes += [0xA3, 0x35, 0x20, 0x96, 0x20] + Array("Phase 2\r\n%R\t".utf8)
        bytes += Array("Réception – Café\r\n%E\r\n".utf8)
        let file = try XerFile(bytes: bytes)
        #expect(file[table: "TASK"]?[0]["name"] == "£5 – Phase 2")
        #expect(file[table: "TASK"]?[1]["name"] == "Réception – Café")
    }

    @Test func aLineThatIsNoRecordCarriesOnTheRowBefore() throws {
        let file = try XerFile(data: Data(
            "ERMHDR\t16.2\t2021-11-10\n%T\tTASKMEMO\n%F\tid\tmemo\n%R\t1\tfirst line\nsecond line\n%R\t2\tx\n%E\n".utf8))
        #expect(file[table: "TASKMEMO"]?[0]["memo"] == "first line\nsecond line")
        #expect(file[table: "TASKMEMO"]?[1]["id"] == "2")
    }

    @Test func notAnExport() {
        #expect(throws: XerError.notXer) { try XerFile(data: Data("Task ID,Name\n".utf8)) }
        #expect(throws: XerError.notXer) { try XerFile(data: Data()) }
    }

    @Test func dates() throws {
        let date = try #require(XerDate("2021-10-31 17:30"))
        #expect(date.year == 2021 && date.month == 10 && date.day == 31 && date.hour == 17 && date.minute == 30)
        #expect(date.description == "2021-10-31 17:30")
        #expect(date.dayText == "31 Oct 2021")
        #expect(XerDate("2024-02-29")?.description == "2024-02-29 00:00")
        #expect(XerDate("2022-03-01 08:00")!.days(since: XerDate("2022-02-28 08:00")!) == 1)
        #expect(XerDate("1999-12-31 23:59")!.days(since: XerDate("1970-01-01 00:00")!) > 10956)
        #expect(XerDate("31/10/2021") == nil)
        #expect(XerDate("2021-13-01") == nil)
    }
}

@Suite struct ScheduleTests {
    @Test func projectActivitiesAndLogic() throws {
        let schedule = try Make.schedule(tasks: [
            .init(id: "1", code: "A100", name: "Excavate", wbs: "11", original: 80, float: 0),
            .init(id: "2", code: "A110", name: "Pour", original: 16, float: 16),
        ], links: [.init(predecessor: "A100", successor: "A110", type: "PR_SS", lag: 24)])
        let project = try #require(schedule.projects.first)
        #expect(project.code == "P1")
        #expect(project.name == "Hospital")
        #expect(project.dataDate?.dayText == "31 Oct 2021")
        #expect(project.wbsPath("11") == "BLD.MEP")
        let excavate = try #require(project.activity(code: "A100"))
        #expect(excavate.originalDurationHours! / project.hoursPerDay(for: excavate) == 10)
        #expect(project.criticalActivities.map(\.code) == ["A100"])
        let link = try #require(project.relationships.first)
        #expect(link.predecessorCode == "A100" && link.successorCode == "A110" && link.type == .startToStart)
        #expect(link.lagHours / project.hoursPerDay(forLagOf: link) == 3)
    }

    @Test func criticalByLongestPathWhenTheProjectSaysSo() throws {
        let schedule = try Make.schedule(criticalPath: "CT_DrivPath", tasks: [
            .init(id: "1", code: "A", name: "a", float: 0),
            .init(id: "2", code: "B", name: "b", float: 40, longestPath: true),
        ])
        #expect(schedule.projects[0].criticalActivities.map(\.code) == ["B"])
    }

    @Test func completedAndLevelOfEffortAreNeverCritical() throws {
        let schedule = try Make.schedule(tasks: [
            .init(id: "1", code: "A", name: "a", status: "TK_Complete", float: 0),
            .init(id: "2", code: "B", name: "b", type: "TT_LOE", float: 0),
        ])
        #expect(schedule.projects[0].criticalActivities.isEmpty)
    }

    @Test func aTenHourCalendarTurnsHoursIntoItsDays() throws {
        let schedule = try Make.schedule(tasks: [.init(id: "1", code: "A", name: "a", calendar: "2", original: 50)],
                                         calendars: [["1", "Y", "Standard", "", "8", "40", ""],
                                                     ["2", "N", "Ten hour", "", "10", "60", ""]])
        let project = schedule.projects[0]
        #expect(project.activities[0].originalDurationHours! / project.hoursPerDay(for: project.activities[0]) == 5)
    }
}

@Suite struct DiffTests {
    static let base: [Make.Task] = [
        .init(id: "1", code: "A100", name: "Excavate", status: "TK_Complete", float: nil,
              actualStart: "2021-09-01 08:00", actualFinish: "2021-09-30 16:00",
              start: "2021-09-01 08:00", finish: "2021-09-30 16:00"),
        .init(id: "2", code: "A110", name: "Pour slab", float: 0, start: "2021-11-01 08:00", finish: "2021-11-12 16:00"),
        .init(id: "3", code: "A120", name: "Frame", float: 40, start: "2021-11-15 08:00", finish: "2021-12-10 16:00"),
        .init(id: "4", code: "A130", name: "Fit out", float: 0),
    ]
    static let links: [Make.Link] = [.init(predecessor: "A100", successor: "A110"),
                                     .init(predecessor: "A110", successor: "A120"),
                                     .init(predecessor: "A120", successor: "A130", type: "PR_SS", lag: 8)]

    func diff(old: [Make.Task] = base, new: [Make.Task], oldLinks: [Make.Link] = links, newLinks: [Make.Link] = links,
              newCode: String = "P1-U2", newDataDate: String = "2021-11-30 00:00",
              newFinish: String = "2022-07-08 16:00") throws -> ProgrammeDiff {
        let a = try Make.schedule(tasks: old, links: oldLinks).projects[0]
        // The update's internal ids differ, as they do once a programme has been copied, so matching is by code.
        let renumbered = new.map { var t = $0; t.id = "9" + t.id; return t }
        let b = try Make.schedule(code: newCode, dataDate: newDataDate, finish: newFinish, tasks: renumbered,
                                  links: newLinks).projects[0]
        return ProgrammeDiff(old: a, new: b)
    }

    @Test func nothingChangedButTheDates() throws {
        let d = try diff(new: Self.base)
        #expect(d.activitiesAdded.isEmpty && d.activitiesRemoved.isEmpty && d.activitiesChanged.isEmpty)
        #expect(d.relationshipsAdded.isEmpty && d.relationshipsRemoved.isEmpty && d.relationshipsChanged.isEmpty)
        #expect(d.dataDateMoveDays == 30)
        #expect(d.finishMoveDays == 8)
        #expect(d.checks.isEmpty)
    }

    @Test func activitiesAddedRemovedAndMoved() throws {
        var new = Self.base
        new.removeAll { $0.code == "A130" }
        new.append(.init(id: "5", code: "A140", name: "Commission", float: 0))
        new[1].finish = "2021-11-19 16:00"
        new[1].original = 80
        new[1].remaining = 80
        let d = try diff(new: new, newLinks: [.init(predecessor: "A100", successor: "A110"),
                                              .init(predecessor: "A110", successor: "A120")])
        #expect(d.activitiesAdded.map(\.code) == ["A140"])
        #expect(d.activitiesRemoved.map(\.code) == ["A130"])
        let pour = try #require(d.activitiesChanged.first { $0.code == "A110" })
        #expect(pour.finishMoveDays == 7)
        #expect(pour.changes.map(\.field) == [.originalDuration, .remainingDuration, .finish])
        #expect(pour.changes[0].old == "5d" && pour.changes[0].new == "10d" && pour.changes[0].days == 5)
        #expect(d.relationshipsRemoved.map(\.successor) == ["A130"])
        #expect(d.checks.map(\.kind) == [.originalDurationsChanged])
    }

    @Test func actualsRewrittenAreFlagged() throws {
        var new = Self.base
        new[0].actualFinish = "2021-10-08 16:00"
        new[0].finish = "2021-10-08 16:00"
        let d = try diff(new: new)
        let excavate = try #require(d.activitiesChanged.first)
        #expect(excavate.changes.map(\.field) == [.finish, .actualFinish])
        #expect(d.checks.first { $0.kind == .actualsChanged }?.activities == ["A100"])
    }

    @Test func progressIsNotAFlag() throws {
        var new = Self.base
        new[1].status = "TK_Active"
        new[1].actualStart = "2021-11-01 08:00"
        let d = try diff(new: new)
        #expect(d.activitiesChanged.first?.changes.map(\.field) == [.status])
        #expect(d.checks.isEmpty)
    }

    @Test func linkTypeAndLagChanges() throws {
        let d = try diff(new: Self.base, newLinks: [
            .init(predecessor: "A100", successor: "A110", type: "PR_SS"),
            .init(predecessor: "A110", successor: "A120"),
            .init(predecessor: "A120", successor: "A130", type: "PR_SS", lag: 16),
            .init(predecessor: "A100", successor: "A130"),
        ])
        #expect(d.relationshipsChanged.count == 2)
        let lag = try #require(d.relationshipsChanged.first { $0.new.successor == "A130" })
        #expect(lag.old.lagDays == 1 && lag.new.lagDays == 2)
        let type = try #require(d.relationshipsChanged.first { $0.new.successor == "A110" })
        #expect(type.old.type == "FS" && type.new.type == "SS")
        #expect(d.relationshipsAdded.map { "\($0.predecessor)→\($0.successor)" } == ["A100→A130"])
        #expect(d.relationshipsRemoved.isEmpty)
    }

    @Test func criticalPathJoinedAndLeft() throws {
        var new = Self.base
        new[2].float = 0
        new[3].float = 24
        let d = try diff(new: new)
        #expect(d.criticalJoined.map(\.activity.code) == ["A120"])
        #expect(d.criticalLeft.map(\.activity.code) == ["A130"])
        #expect(d.criticalLeft[0].activity.totalFloatDays == 3)
    }

    @Test func dataDateGoingBackIsFlagged() throws {
        let d = try diff(new: Self.base, newDataDate: "2021-10-01 00:00")
        #expect(d.checks.map(\.kind) == [.dataDateNotAdvanced])
    }

    @Test func constraintsAndSmallMovesLeftOut() throws {
        var new = Self.base
        new[3].constraint = "CS_MEOB"
        new[3].constraintDate = "2022-06-30 16:00"
        new[2].finish = "2021-12-10 17:00"
        let a = try Make.schedule(tasks: Self.base, links: Self.links).projects[0]
        let b = try Make.schedule(dataDate: "2021-11-30 00:00", tasks: new, links: Self.links).projects[0]
        var options = ProgrammeDiff.Options()
        options.minimumMoveDays = 1
        let d = ProgrammeDiff(old: a, new: b, options: options)
        #expect(d.activitiesChanged.map(\.code) == ["A130"])
        #expect(d.activitiesChanged[0].changes[0].new == "Finish on or before 30 Jun 2022")
        #expect(d.checks.map(\.kind) == [.constraintsChanged])
    }

    @Test func markdownAndJSON() throws {
        var new = Self.base
        new[2].name = "Frame | roof"
        new[2].float = 0
        let d = try diff(new: new)
        let markdown = d.markdown()
        #expect(markdown.hasPrefix("# Programme comparison\n"))
        #expect(markdown.contains("| Finish | 30 Jun 2022 | 8 Jul 2022 | +8d, +6wd |"))
        #expect(markdown.contains("Name Frame → Frame \\| roof"))
        #expect(markdown.contains("## Joined the critical path (1)"))
        let decoded = try JSONSerialization.jsonObject(with: d.json()) as? [String: Any]
        #expect((decoded?["finishMoveDays"] as? Double) == 8)
    }
}

/// Two real exports, if given: `XERKIT_OLD=… XERKIT_NEW=… swift test --filter RealFiles`. Nothing from them is
/// printed but counts and timings, as they are usually someone's confidential programme.
@Suite struct RealFiles {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["XERKIT_OLD"] != nil))
    func readAndCompare() throws {
        let environment = ProcessInfo.processInfo.environment
        let clock = ContinuousClock()
        var old: Schedule!
        var new: Schedule!
        let reading = try clock.measure {
            old = try Schedule(contentsOf: URL(fileURLWithPath: environment["XERKIT_OLD"]!))
            new = try Schedule(contentsOf: URL(fileURLWithPath: environment["XERKIT_NEW"]!))
        }
        let a = try #require(old.projects.first), b = try #require(new.projects.first)
        var d: ProgrammeDiff!
        let comparing = clock.measure { d = ProgrammeDiff(old: a, new: b) }
        let markdown = d.markdown(limit: nil)
        print("""
            read both in \(reading), compared in \(comparing)
            projects: \(old.projects.count) and \(new.projects.count)
            activities: \(a.activities.count) → \(b.activities.count), relationships: \(a.relationships.count) → \(b.relationships.count)
            critical: \(a.criticalActivities.count) → \(b.criticalActivities.count) (\(b.criticalPath))
            data date moved \(d.dataDateMoveDays ?? .nan) days, finish \(d.finishMoveDays ?? .nan) days
            added \(d.activitiesAdded.count), removed \(d.activitiesRemoved.count), changed \(d.activitiesChanged.count)
            links added \(d.relationshipsAdded.count), removed \(d.relationshipsRemoved.count), changed \(d.relationshipsChanged.count)
            critical joined \(d.criticalJoined.count), left \(d.criticalLeft.count); calendars changed \(d.calendarsChanged.count)
            checks: \(d.checks.map { "\($0.kind.rawValue) \($0.activities.count)" })
            markdown: \(markdown.count) characters
            """)
        var fields: [String: Int] = [:]
        for change in d.activitiesChanged { for field in change.changes { fields[field.field.rawValue, default: 0] += 1 } }
        print("fields changed:", fields.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        let actuals = d.activitiesChanged.flatMap(\.changes).filter { $0.field == .actualStart || $0.field == .actualFinish }
        let takenAway = actuals.filter { $0.new == nil }.count
        let moves = actuals.compactMap(\.days).map(abs)
        print("actual dates: \(takenAway) taken away, \(moves.count) moved; moved under a day \(moves.filter { $0 < 1 }.count), "
              + "1–7 days \(moves.filter { $0 >= 1 && $0 <= 7 }.count), over 7 days \(moves.filter { $0 > 7 }.count)")
        let oldDataDate = a.dataDate!
        let afterOldDataDate = actuals.filter { $0.old.flatMap(XerDate.init).map { $0 > oldDataDate } ?? false }.count
        let statuses = Dictionary(grouping: d.activitiesChanged.filter { $0.changes.contains { $0.field == .actualStart } },
                                  by: { a.activity(code: $0.code)!.status.label + " → " + b.activity(code: $0.code)!.status.label })
            .mapValues(\.count)
        print("actual dates after the old data date: \(afterOldDataDate); actual start changes by status:", statuses)
        let calendars = b.calendars.values.filter { $0.pattern != nil }.count
        let working = d.activitiesChanged.filter { $0.finishMoveDays != nil }
        print("calendars read: \(calendars) of \(b.calendars.count); finish moves with working days: "
              + "\(working.filter { $0.finishMoveWorkingDays != nil }.count) of \(working.count); "
              + "project finish \(d.finishMoveWorkingDays ?? .nan) working days")
        print("activity code types: \(b.activityCodeTypes.count), activities with codes: "
              + "\(b.activities.filter { !$0.codes.isEmpty }.count), with resources: "
              + "\(b.activities.filter { !$0.assignments.isEmpty }.count), resources changed: \(d.resourcesChanged.count); "
              + "baselines in the export: \(new.baselines.count)")
        if let id = b.defaultCalendarID, let calendar = b.calendars[id], let pattern = calendar.pattern {
            print("default calendar: \(calendar.hoursPerDay ?? .nan)h a day, minutes Sun–Sat \(pattern.weekTotals), "
                  + "\(pattern.exceptions.count) exceptions; finish \(b.scheduledFinish!) from \(a.scheduledFinish!)")
        }
        print("user fields: \(new.userFieldTypes.count) types, activities with values: "
              + "\(b.activities.filter { !$0.userFields.isEmpty }.count); roles \(new.roles.count), curves \(new.curves.count), "
              + "resources with a calendar \(new.resources.values.filter { $0.calendarID != nil }.count) of \(new.resources.count)")
        let original = try Data(contentsOf: URL(fileURLWithPath: environment["XERKIT_OLD"]!))
        let rewritten = XerWriter(try XerFile(data: original)).data()
        print("written back: \(rewritten == original ? "identical" : "differs") (\(original.count) and \(rewritten.count) bytes)")
        var profile: [SpreadAmount] = []
        let spreading = clock.measure { profile = b.resourceProfile(by: .month) }
        let spreadUnits = profile.reduce(0) { $0 + $1.units }, spreadCost = profile.reduce(0) { $0 + $1.cost }
        let units = b.activities.flatMap(\.assignments).reduce(0) { $0 + $1.unitsAtCompletion }
        let cost = b.activities.flatMap(\.assignments).reduce(0) { $0 + $1.costAtCompletion }
        print("spread by month in \(spreading): \(profile.count) months; units \(Format.number(spreadUnits)) of "
              + "\(Format.number(units)), cost \(Format.number(spreadCost)) of \(Format.number(cost)); "
              + "resources priced \(b.resources.values.filter { !$0.rates.isEmpty }.count)")
        let summary = d.summary()
        print("longest path: \(d.longestPath.count) (traced \(d.longestPathTraced)), joined \(d.longestPath.filter { !$0.wasOnPath }.count), left \(d.longestPathLeft.count); moved apart elsewhere \(summary.movedApartElsewhere)")
        print("summary: moved apart \(summary.movedApart.count), edited \(summary.edited.count), left out "
              + "\(summary.activitiesLeftOut); critical joined \(summary.criticalJoined.count), left \(summary.criticalLeft.count) "
              + "(+\(summary.criticalCompleted) finished); logic \(summary.relationshipsAdded.count)/\(summary.relationshipsRemoved.count)/"
              + "\(summary.relationshipsChanged.count), left out \(summary.relationshipsLeftOut); "
              + "markdown \(summary.markdown().count) characters, in full \(summary.markdown(limit: nil).count)")
        let apart = summary.movedApart.compactMap(\.ownMoveDays)
        print("moved apart by: under 5d \(apart.filter { abs($0) < 5 }.count), 5–30d \(apart.filter { abs($0) >= 5 && abs($0) <= 30 }.count), "
              + "over 30d \(apart.filter { abs($0) > 30 }.count); later \(apart.filter { $0 > 0 }.count), earlier \(apart.filter { $0 < 0 }.count)")
        let reasons = Dictionary(grouping: d.criticalLeft, by: { $0.reason?.rawValue ?? "float" }).mapValues(\.count)
        print("left the critical path:", reasons)
    }
}

/// Exports written by other software than P6 bend the format; they're read where they can be.
@Suite struct OtherSoftwareTests {
    @Test func noProjectTable() throws {
        let file = try XerFile(data: Data(Make.xer([
            ("TASK", ["task_id", "proj_id", "task_code", "task_name"], [["1", "", "A", "a"], ["2", "", "B", "b"]]),
            ("TASKPRED", ["task_pred_id", "task_id", "pred_task_id", "proj_id", "pred_type"], [["1", "2", "1", "", "PR_FS"]]),
        ]).utf8))
        let schedule = try Schedule(file)
        #expect(schedule.projects.map(\.code) == ["Project"])
        #expect(schedule.projects[0].activities.count == 2 && schedule.projects[0].relationships.count == 1)
        #expect(throws: XerError.missingTable("PROJECT")) { try Schedule(XerFile(data: Data(Make.xer([("CALENDAR", ["clndr_id"], [["1"]])]).utf8))) }
    }

    @Test func emptyProjectIDs() throws {
        let schedule = try Schedule(XerFile(data: Data(Make.xer([
            ("PROJECT", ["proj_id", "proj_short_name", "export_flag"], [["", "EventsExample", "Y"]]),
            ("TASK", ["task_id", "proj_id", "task_code", "task_name"], [["1", "", "A", "a"]]),
        ]).utf8)))
        #expect(schedule.projects.map(\.code) == ["EventsExample"] && schedule.projects[0].activities.count == 1)
    }

    @Test func aTracedPathStartsFromEveryActivityFinishingLast() throws {
        // D and E both finish last; D has no predecessor, E is driven by C, which is driven by B.
        let schedule = try Make.schedule(tasks: [
            .init(id: "1", code: "B", name: "b", start: "2021-11-01 08:00", finish: "2021-11-05 16:00"),
            .init(id: "2", code: "C", name: "c", start: "2021-11-08 08:00", finish: "2021-11-12 16:00"),
            .init(id: "3", code: "D", name: "d", start: "2021-11-15 08:00", finish: "2021-11-19 16:00"),
            .init(id: "4", code: "E", name: "e", start: "2021-11-15 08:00", finish: "2021-11-19 16:00"),
        ], links: [.init(predecessor: "B", successor: "C"), .init(predecessor: "C", successor: "E")])
        let project = schedule.projects[0]
        #expect(project.longestPathIsTraced)
        #expect(project.longestPath.map(\.code) == ["B", "C", "D", "E"])
    }
}
