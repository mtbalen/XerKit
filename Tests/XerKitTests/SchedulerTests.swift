import Foundation
import Testing
@testable import XerKit

/// Scheduling from the data date (Sunday 31 October 2021) on a Monday-to-Friday, 08:00 to 16:00 calendar.
@Suite struct SchedulerTests {
    static func project(_ tasks: [Make.Task], _ links: [Make.Link] = []) throws -> Project {
        try Make.schedule(tasks: tasks, links: links).projects[0]
    }

    static func task(_ code: String, hours: Double, status: String = "TK_NotStart", actualStart: String = "",
                     actualFinish: String = "") -> Make.Task {
        Make.Task(id: code, code: code, name: code, status: status, original: hours, remaining: hours,
                  actualStart: actualStart, actualFinish: actualFinish)
    }

    static func dates(_ project: Project, _ code: String) -> (String, String) {
        let a = project.activity(code: code)!
        return (a.earlyStart?.description ?? "", a.earlyFinish?.description ?? "")
    }

    @Test func finishToStartOverAWeekendWithALag() throws {
        let p = try Self.project([Self.task("A", hours: 40), Self.task("B", hours: 16), Self.task("C", hours: 8)],
                                 [.init(predecessor: "A", successor: "B", lag: 8)])
        let own = p.rescheduled().project
        #expect(Self.dates(own, "A") == ("2021-11-01 08:00", "2021-11-05 16:00"))
        // A day's lag after Friday's finish runs through Monday, so B starts on Tuesday.
        #expect(Self.dates(own, "B") == ("2021-11-09 08:00", "2021-11-10 16:00"))
        #expect(own.scheduledFinish?.description == "2021-11-10 16:00")
        #expect(own.activity(code: "A")?.totalFloatHours == 0)
        #expect(own.activity(code: "C")?.totalFloatHours == 56)
        #expect(own.activity(code: "C")?.freeFloatHours == 56)
        #expect(Set(own.longestPath.map(\.code)) == ["A", "B"])
    }

    /// A project calendar that inherits from a global one takes its holidays, unless it changes the day itself.
    @Test func holidaysInheritedFromTheBaseCalendar() throws {
        let global = Make.calendar(exceptions: [("2021-11-02", nil), ("2021-11-03", nil)])
        let own = Make.calendar(exceptions: [("2021-11-03", ("08:00", "16:00"))])
        let p = try Make.schedule(tasks: [Self.task("A", hours: 24)],
                                  calendars: [["1", "Y", "Project", "100", "8", "40", own, "9"],
                                              ["9", "N", "Global", "", "8", "40", global]]).projects[0]
        #expect(p.calendars["1"]?.baseCalendarID == "9")
        // Tuesday is a holiday from the global calendar; Wednesday the project calendar works itself.
        #expect(Self.dates(p.rescheduled().project, "A") == ("2021-11-01 08:00", "2021-11-04 16:00"))
    }

    /// From a completed activity only the lag left at the data date counts: forward from its early date, which
    /// unfinished work before it can push, and back from its successor.
    @Test func aCompletedActivityKeepsOnlyTheLagLeft() throws {
        // A finished at noon on Friday 29 October, four working hours before the data date, but P (two days, not
        // started) still comes before it, so A's early dates are pushed to Tuesday 16:00.
        let p = try Self.project([Self.task("P", hours: 16),
                                  Self.task("A", hours: 0, status: "TK_Complete", actualStart: "2021-10-25 08:00",
                                            actualFinish: "2021-10-29 12:00"),
                                  Self.task("B", hours: 8)],
                                 [.init(predecessor: "P", successor: "A"), .init(predecessor: "A", successor: "B", lag: 8)])
        let own = p.rescheduled().project
        #expect(own.activity(code: "A")?.earlyFinish?.description == "2021-11-02 16:00")
        // Four of the eight hours' lag are left: from Tuesday 16:00 they run to Wednesday noon.
        #expect(Self.dates(own, "B") == ("2021-11-03 12:00", "2021-11-04 12:00"))

        // Finished long ago, A's lag is spent, and its late finish is B's late start.
        let q = try Self.project([Self.task("A", hours: 0, status: "TK_Complete", actualStart: "2021-10-04 08:00",
                                            actualFinish: "2021-10-08 16:00"),
                                  Self.task("B", hours: 16)],
                                 [.init(predecessor: "A", successor: "B", lag: 16)]).rescheduled().project
        #expect(q.activity(code: "A")?.lateFinish == q.activity(code: "B")?.lateStart)
    }

    /// A milestone to be reached as late as possible, moved up against what follows it, is on the longest path,
    /// and the work before it, which no longer holds it, isn't.
    @Test func aLatestPossibleMilestoneOnTheLongestPath() throws {
        var m = Make.Task(id: "M", code: "M", name: "M", type: "TT_FinMile", original: 0, remaining: 0)
        m.constraint = "CS_ALAP"
        let p = try Self.project([Self.task("A", hours: 8), m, Self.task("C", hours: 40), Self.task("B", hours: 8)],
                                 [.init(predecessor: "A", successor: "M"), .init(predecessor: "M", successor: "B"),
                                  .init(predecessor: "C", successor: "B")])
        let own = p.rescheduled().project
        #expect(own.activity(code: "M")?.earlyFinish?.description == "2021-11-05 16:00")
        #expect(own.activities.filter(\.onLongestPath).map(\.code).sorted() == ["B", "C", "M"])
    }

    @Test func startToStartAndFinishToFinish() throws {
        let p = try Self.project([Self.task("A", hours: 40), Self.task("B", hours: 24), Self.task("C", hours: 8)],
                                 [.init(predecessor: "A", successor: "B", type: "PR_SS", lag: 16),
                                  .init(predecessor: "A", successor: "C", type: "PR_FF", lag: 8)])
        let own = p.rescheduled().project
        #expect(Self.dates(own, "B") == ("2021-11-03 08:00", "2021-11-05 16:00"))
        // Finishing a day after A, C starts as late as its duration allows.
        #expect(Self.dates(own, "C") == ("2021-11-08 08:00", "2021-11-08 16:00"))
        #expect(own.activity(code: "B")?.freeFloatHours == 8)
    }

    @Test func retainedLogicAndProgressOverride() throws {
        let p = try Self.project([Self.task("A", hours: 40),
                                  Make.Task(id: "B", code: "B", name: "B", status: "TK_Active", original: 24, remaining: 8,
                                            actualStart: "2021-10-20 08:00")],
                                 [.init(predecessor: "A", successor: "B")])
        // The rest of B waits for A, which it was meant to follow.
        #expect(Self.dates(p.rescheduled().project, "B") == ("2021-11-08 08:00", "2021-11-08 16:00"))
        var options = SchedulingOptions()
        options.progressOverride = true
        #expect(Self.dates(p.rescheduled(options: options).project, "B") == ("2021-11-01 08:00", "2021-11-01 16:00"))
    }

    @Test func workDoneOutOfSequenceStillHoldsWhatFollows() throws {
        let p = try Self.project([Self.task("A", hours: 40),
                                  Self.task("B", hours: 16, status: "TK_Complete", actualStart: "2021-10-20 08:00",
                                            actualFinish: "2021-10-21 16:00"),
                                  Self.task("C", hours: 8)],
                                 [.init(predecessor: "A", successor: "B"), .init(predecessor: "B", successor: "C")])
        let own = p.rescheduled().project
        // B finished early, but under retained logic its early dates wait for A, and C waits for B.
        #expect(Self.dates(own, "B") == ("2021-11-05 16:00", "2021-11-05 16:00"))
        #expect(Self.dates(own, "C") == ("2021-11-08 08:00", "2021-11-08 16:00"))
        #expect(own.activity(code: "B")?.actualFinish?.description == "2021-10-21 16:00")
    }

    @Test func constraints() throws {
        var a = Self.task("A", hours: 16)
        a.constraint = "CS_MSOA"
        a.constraintDate = "2021-11-03 08:00"
        var b = Self.task("B", hours: 8)
        b.constraint = "CS_MEOB"
        b.constraintDate = "2021-11-04 16:00"
        let own = try Self.project([a, b], [.init(predecessor: "A", successor: "B")]).rescheduled().project
        #expect(Self.dates(own, "A") == ("2021-11-03 08:00", "2021-11-04 16:00"))
        // B can't finish by Thursday: a day's negative float, passed back to A.
        #expect(own.activity(code: "B")?.totalFloatHours == -8)
        #expect(own.activity(code: "A")?.totalFloatHours == -8)
    }

    @Test func asLateAsPossibleUsesItsFreeFloat() throws {
        var b = Self.task("B", hours: 8)
        b.constraint = "CS_ALAP"
        let own = try Self.project([Self.task("A", hours: 40), b, Self.task("C", hours: 8)],
                                   [.init(predecessor: "A", successor: "C"), .init(predecessor: "B", successor: "C")])
            .rescheduled().project
        #expect(Self.dates(own, "B") == ("2021-11-05 08:00", "2021-11-05 16:00"))
    }

    /// A completed successor, its early dates pushed to where the work before it finishes, holds an activity to be
    /// done as late as possible too.
    @Test func asLateAsPossibleHeldByACompletedSuccessor() throws {
        var b = Self.task("B", hours: 8)
        b.constraint = "CS_ALAP"
        let own = try Self.project([Self.task("A", hours: 40), b,
                                    Self.task("C", hours: 0, status: "TK_Complete", actualStart: "2021-10-20 08:00",
                                              actualFinish: "2021-10-21 16:00"),
                                    Self.task("E", hours: 80)],
                                   [.init(predecessor: "A", successor: "C"), .init(predecessor: "B", successor: "C")])
            .rescheduled().project
        // C's early dates wait for A until Friday 16:00, and B finishes then, not at the project's finish.
        #expect(Self.dates(own, "B") == ("2021-11-05 08:00", "2021-11-05 16:00"))
    }

    /// A level of effort's finish is set by its successor, and on the longest path P6 counts it as driving it, and
    /// what starts the level of effort as driving that.
    @Test func theLongestPathRunsThroughALevelOfEffort() throws {
        var loe = Self.task("L", hours: 8)
        loe.type = "TT_LOE"
        let m = Make.Task(id: "M", code: "M", name: "M", type: "TT_FinMile", original: 0, remaining: 0)
        let own = try Self.project([Self.task("S", hours: 8), Self.task("B", hours: 40), loe, m],
                                   [.init(predecessor: "S", successor: "L"), .init(predecessor: "L", successor: "M", type: "PR_FF"),
                                    .init(predecessor: "B", successor: "M")])
            .rescheduled().project
        #expect(Self.dates(own, "L") == ("2021-11-02 08:00", "2021-11-05 16:00"))
        #expect(own.activities.filter(\.onLongestPath).map(\.code).sorted() == ["B", "L", "M", "S"])
    }

    @Test func levelOfEffortSpansWhatItIsLinkedTo() throws {
        var loe = Self.task("L", hours: 8)
        loe.type = "TT_LOE"
        let own = try Self.project([Self.task("A", hours: 16), Self.task("B", hours: 16), loe],
                                   [.init(predecessor: "A", successor: "B"),
                                    .init(predecessor: "A", successor: "L", type: "PR_SS"),
                                    .init(predecessor: "L", successor: "B", type: "PR_FF")])
            .rescheduled()
        #expect(Self.dates(own.project, "L") == ("2021-11-01 08:00", "2021-11-04 16:00"))
        #expect(own.loopLinks.isEmpty)
    }

    @Test func aLoopIsBrokenAndReported() throws {
        let own = try Self.project([Self.task("A", hours: 8), Self.task("B", hours: 8)],
                                   [.init(predecessor: "A", successor: "B"), .init(predecessor: "B", successor: "A")])
            .rescheduled()
        #expect(own.loopLinks.count == 1)
        #expect(own.finish?.description == "2021-11-02 16:00")
    }

    @Test func anExportP6ScheduledMatchesItself() throws {
        var a = Self.task("A", hours: 40), b = Self.task("B", hours: 16)
        (a.start, a.finish, a.float, a.longestPath) = ("2021-11-01 08:00", "2021-11-05 16:00", 0, true)
        (b.start, b.finish, b.float, b.longestPath) = ("2021-11-08 08:00", "2021-11-09 16:00", 0, true)
        let p = try Self.project([a, b], [.init(predecessor: "A", successor: "B")])
        let check = p.checkSchedule()
        #expect(check.activities == 2)
        #expect(check.sameEarlyStart == 2)
        #expect(check.sameEarlyFinish == 2)
        #expect(check.sameTotalFloat == 2)
        #expect(check.longestPathBoth == 2)
        // Without late dates in the export, the late finish can't be checked, so the match isn't exact.
        #expect(check.different == ["A", "B"] && !check.isExact)
    }
}
