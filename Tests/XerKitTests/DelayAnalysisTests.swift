import Foundation
import Testing
@testable import XerKit

/// On a Monday-to-Friday, 08:00 to 16:00 calendar: A (5 days) then B (2 days), from Monday 1 November 2021.
@Suite struct DelayAnalysisTests {
    static func date(_ text: String) -> XerDate { XerDate(text)! }

    static func programme() throws -> Project {
        try Make.schedule(finish: "2021-11-09 16:00",
                          tasks: [Make.Task(id: "1", code: "A", name: "Piling", original: 40, remaining: 40),
                                  Make.Task(id: "2", code: "B", name: "Frame", original: 16, remaining: 16,
                                            start: "2021-11-08 08:00", finish: "2021-11-09 16:00")],
                          links: [.init(predecessor: "A", successor: "B")]).projects[0]
    }

    @Test func aFragnetOnTheLongestPathDelaysTheFinish() throws {
        let fragnet = Fragnet(name: "Late drawings",
                              activities: [.init(code: "X1", name: "Redesign", durationHours: 56,
                                                 startOnOrAfter: Self.date("2021-11-01 08:00"))],
                              links: [.init(predecessor: "X1", successor: "B")])
        let impact = try Self.programme().timeImpact(of: fragnet)
        #expect(impact.unimpactedFinish?.description == "2021-11-09 16:00")
        // Seven days of redesign from Monday hold B until Wednesday the 10th.
        #expect(impact.impactedFinish?.description == "2021-11-11 16:00")
        #expect(impact.delayWorkingDays == 2 && impact.delayDays == 2)
        #expect(impact.path.map(\.code) == ["X1", "B"])
        #expect(impact.fragnetActivities.first?.totalFloatDays == 0)
        #expect(impact.moved.map(\.code) == ["B"] && impact.moved.first?.workingDays == 2)
        #expect(impact.impacted.activity(code: "A")?.totalFloatHours == 16)
        let markdown = impact.markdown()
        #expect(markdown.contains("Delay to the finish: +2d working, +2d calendar."))
        #expect(markdown.contains("X1 → B"))
        // The programme made here has no late dates, so XerKit can't have reproduced P6's, and the report says so.
        #expect(!impact.isVerified && impact.check.different.sorted() == ["A", "B"])
        #expect(impact.relevantDifferences.contains("B"))
        #expect(markdown.contains("**Check against P6:** XerKit's dates differ from P6's for 2 of 2 open activities."))
        #expect(markdown.contains("may not be what P6 would give"))
    }

    @Test func aFragnetWithFloatDelaysNothing() throws {
        let fragnet = Fragnet(name: "Extra survey", activities: [.init(code: "X1", name: "Survey", durationHours: 16)],
                              links: [.init(predecessor: "X1", successor: "B")])
        let impact = try Self.programme().timeImpact(of: fragnet)
        #expect(impact.delayWorkingDays == 0)
        #expect(impact.path.isEmpty)
        #expect(impact.fragnetActivities.first?.totalFloatDays == 3)
        #expect(impact.markdown().contains("The fragnet is not on the longest path."))
    }

    @Test func badFragnetsAreRefused() throws {
        let p = try Self.programme()
        #expect(throws: DelayAnalysisError.unknownActivity("Z")) {
            try p.timeImpact(of: Fragnet(name: "", activities: [.init(code: "X", name: "", durationHours: 8)],
                                         links: [.init(predecessor: "X", successor: "Z")]))
        }
        #expect(throws: DelayAnalysisError.activityIDInUse("A")) {
            try p.timeImpact(of: Fragnet(name: "", activities: [.init(code: "A", name: "", durationHours: 8)], links: []))
        }
    }

    /// A week later A has two days left when it should have finished, and B has grown by a day.
    static func secondUpdate() throws -> Project {
        try Make.schedule(code: "U2", dataDate: "2021-11-07 00:00", finish: "2021-11-12 16:00",
                          tasks: [Make.Task(id: "1", code: "A", name: "Piling", status: "TK_Active", original: 40,
                                            remaining: 16, actualStart: "2021-11-01 08:00",
                                            start: "2021-11-01 08:00", finish: "2021-11-09 16:00"),
                                  Make.Task(id: "2", code: "B", name: "Frame", original: 24, remaining: 24,
                                            start: "2021-11-10 08:00", finish: "2021-11-12 16:00")],
                          links: [.init(predecessor: "A", successor: "B")]).projects[0]
    }

    @Test func windowsSplitIntoProgressAndRevisions() throws {
        let analysis = try WindowsAnalysis(updates: [Self.secondUpdate(), Self.programme()])
        let window = try #require(analysis.windows.first)
        #expect(window.from.code == "P1" && window.to.code == "U2")
        #expect(window.dataDateMoveDays == 7)
        #expect(window.finishMoveDays == 3 && window.finishMoveWorkingDays == 3)
        // A's slow progress cost two days; B's extra day is a revision.
        #expect(window.halfStep?.halfStepFinish?.description == "2021-11-11 16:00")
        #expect(window.halfStep?.progressWorkingDays == 2)
        #expect(window.halfStep?.revisionsWorkingDays == 1)
        // A was the work on the longest path in the window, and slipped two days.
        #expect(window.drivers.map(\.code) == ["A"])
        #expect(window.drivers.first?.slipWorkingDays == 2 && window.drivers.first?.stillOnLongestPath == true)
        #expect(analysis.totalFinishMoveWorkingDays == 3)
        let markdown = analysis.markdown()
        #expect(markdown.contains("| 1: P1 → U2 | 31 Oct 2021 → 7 Nov 2021 | 9 Nov 2021 → 12 Nov 2021 | +3d | +3d | +2d | +1d |"))
        #expect(window.halfStep?.isVerified == false && markdown.contains("| +2d | +1d | **no** |"))
        #expect(throws: DelayAnalysisError.tooFewUpdates) { try WindowsAnalysis(updates: [Self.programme()]) }
    }

    @Test func theHalfStepKeepsTheOldLogicAndDurations() throws {
        let half = WindowsAnalysis.halfStep(from: try Self.programme(), to: try Self.secondUpdate())
        #expect(half.dataDate?.description == "2021-11-07 00:00")
        #expect(half.activity(code: "A")?.remainingDurationHours == 16)
        #expect(half.activity(code: "A")?.actualStart?.description == "2021-11-01 08:00")
        #expect(half.activity(code: "B")?.remainingDurationHours == 16)
    }
}
