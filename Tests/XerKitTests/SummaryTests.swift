import Foundation
import Testing
@testable import XerKit

@Suite struct SummaryTests {
    /// B → C → D on the longest path, Monday to Friday a week each; E on its own, off the path.
    static func tasks(bFinish: String = "2021-11-05 16:00", bOriginal: Double = 40, shift: Int = 0,
                      eFinish: String = "2021-11-03 16:00", marked: Bool = true) -> [Make.Task] {
        func week(_ day: Int) -> (String, String) {
            let start = XerDate(year: 2021, month: 11, day: day, hour: 8), finish = XerDate(year: 2021, month: 11, day: day + 4, hour: 16)
            return (start.description, finish.description)
        }
        let c = week(8 + shift), d = week(15 + shift)
        return [
            .init(id: "2", code: "B", name: "Steel", original: bOriginal, float: 0, start: "2021-11-01 08:00",
                  finish: bFinish, longestPath: marked),
            .init(id: "3", code: "C", name: "Deck", float: 0, start: c.0, finish: c.1, longestPath: marked),
            .init(id: "4", code: "D", name: "Roof", float: 0, start: d.0, finish: d.1, longestPath: marked),
            .init(id: "5", code: "E", name: "Signage", float: 200, start: "2021-11-01 08:00", finish: eFinish),
        ]
    }
    static let links: [Make.Link] = [.init(predecessor: "B", successor: "C"), .init(predecessor: "C", successor: "D")]

    func diff(marked: Bool = true) throws -> ProgrammeDiff {
        let old = try Make.schedule(finish: "2021-11-19 16:00", tasks: Self.tasks(marked: marked), links: Self.links)
        // B takes a week longer; C and D only follow it; E slips a week by itself.
        let new = try Make.schedule(dataDate: "2021-11-01 00:00", finish: "2021-11-26 16:00",
                                    tasks: Self.tasks(bFinish: "2021-11-12 16:00", bOriginal: 80, shift: 7,
                                                      eFinish: "2021-11-10 16:00", marked: marked),
                                    links: Self.links)
        return ProgrammeDiff(old: old.projects[0], new: new.projects[0])
    }

    @Test func theDelayStartsWhereTheDurationChanged() throws {
        let d = try diff()
        let own = Dictionary(uniqueKeysWithValues: d.activitiesChanged.map { ($0.code, $0.ownMoveDays) })
        #expect(own["B"] == 7)
        #expect(own["C"] == 0 && own["D"] == 0)
        #expect(own["E"] == 7)
    }

    @Test func theSummaryKeepsTheLongestPathAndWhereTheDelayStarted() throws {
        let d = try diff()
        #expect(d.longestPath.map(\.activity.code) == ["B", "C", "D"])
        #expect(d.longestPath.allSatisfy(\.wasOnPath) && !d.longestPathTraced)
        let summary = d.summary()
        #expect(summary.movedApart.map(\.code) == ["B"])
        #expect(summary.movedApart[0].changes.map(\.field) == [.originalDuration, .finish])
        #expect(summary.movedApartElsewhere == 1)
        #expect(summary.activitiesLeftOut == 3)
        let markdown = summary.markdown()
        #expect(markdown.contains("# Programme comparison: summary"))
        #expect(markdown.contains("## Longest path (3)"))
        #expect(markdown.contains("| B | Steel | 1 Nov 2021 | 12 Nov 2021 | +7d | +7d |  | Original duration 5d → 10d (+5d) |"))
        #expect(markdown.contains("| C | Deck | 15 Nov 2021 | 19 Nov 2021 | +7d |  |  |  |"))
        #expect(markdown.contains("1 activity off the longest path moved apart from their predecessors too"))
        #expect(markdown.contains("3 other activities changed, but not where a delay to the finish starts, and not by hand;"))
    }

    @Test func anEditMadeToManyActivitiesIsListedOnce() throws {
        let tasks = (1...12).map { Make.Task(id: "\($0)", code: "A\($0)", name: "a") }
        let calendar = { (name: String) in [["1", "Y", name, "", "8", "40", Make.calendar()]] }
        let old = try Make.schedule(tasks: tasks, calendars: calendar("Standard 5 day"))
        var moved = tasks
        moved[0].wbs = "11"
        let new = try Make.schedule(dataDate: "2021-11-30 00:00", tasks: moved, calendars: calendar("Five day"))
        let summary = ProgrammeDiff(old: old.projects[0], new: new.projects[0]).summary()
        #expect(summary.editedInBulk.count == 1)
        #expect(summary.editedInBulk.first?.field == .calendar)
        #expect(summary.editedInBulk.first?.activities == 12)
        #expect(summary.edited.map(\.code) == ["A1"])
        #expect(summary.edited.first?.changes.map(\.field) == [.wbs])
        let markdown = summary.markdown()
        #expect(markdown.contains("## Edited in bulk (1)"))
        #expect(markdown.contains("| Calendar |  | Standard 5 day → Five day | 12 |  |"))
    }

    @Test func aPathIsTracedWhereNoneIsMarked() throws {
        let d = try diff(marked: false)
        #expect(d.longestPathTraced)
        #expect(d.longestPath.map(\.activity.code) == ["B", "C", "D"])
        #expect(d.summary().movedApart.map(\.code) == ["B"])
    }

    @Test func logicAwayFromTheCriticalPathIsCountedNotListed() throws {
        let old = try Make.schedule(tasks: Self.tasks(), links: Self.links)
        let new = try Make.schedule(dataDate: "2021-11-30 00:00", tasks: Self.tasks(),
                                    links: Self.links + [.init(predecessor: "E", successor: "D", type: "PR_SS"),
                                                         .init(predecessor: "B", successor: "E")])
        let summary = ProgrammeDiff(old: old.projects[0], new: new.projects[0]).summary()
        // E isn't critical, but D and B are: both links touch the critical path.
        #expect(summary.relationshipsAdded.count == 2 && summary.relationshipsLeftOut == 0)
        let lonely = try Make.schedule(dataDate: "2021-11-30 00:00", tasks: Self.tasks() + [.init(id: "6", code: "F", name: "f", float: 300)],
                                       links: Self.links + [.init(predecessor: "E", successor: "F")])
        let other = ProgrammeDiff(old: old.projects[0], new: lonely.projects[0]).summary()
        #expect(other.relationshipsAdded.isEmpty && other.relationshipsLeftOut == 1)
    }
}
