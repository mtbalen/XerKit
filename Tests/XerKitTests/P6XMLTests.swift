import Foundation
import Testing
@testable import XerKit

@Suite struct P6XMLTests {
    static func xml(finishB: String = "2021-11-05T16:59:00", baseline: Bool = true) -> String {
        let work = "<WorkTime><Start>08:00:00</Start><Finish>11:59:00</Finish></WorkTime><WorkTime><Start>13:00:00</Start><Finish>16:59:00</Finish></WorkTime>"
        func day(_ name: String, working: Bool) -> String {
            "<StandardWorkHours><DayOfWeek>\(name)</DayOfWeek>\(working ? work : "")</StandardWorkHours>"
        }
        let week = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
            .map { day($0, working: $0 != "Sunday" && $0 != "Saturday") }.joined()
        func activity(_ id: Int, _ code: String, _ name: String, start: String, finish: String, longest: Bool,
                      extra: String = "") -> String {
            """
            <Activity><ObjectId>\(id)</ObjectId><Id>\(code)</Id><Name>\(name)</Name><Type>Task Dependent</Type>
            <Status>Not Started</Status><WBSObjectId>20</WBSObjectId><CalendarObjectId>1</CalendarObjectId>
            <PlannedDuration>40</PlannedDuration><RemainingDuration>40</RemainingDuration><TotalFloat>0</TotalFloat>
            <EarlyStartDate>\(start)</EarlyStartDate><EarlyFinishDate>\(finish)</EarlyFinishDate>
            <StartDate>\(start)</StartDate><FinishDate>\(finish)</FinishDate>
            \(extra.contains("PrimaryConstraintType") ? "" : "<PrimaryConstraintType></PrimaryConstraintType>")<IsLongestPath>\(longest)</IsLongestPath>\(extra)</Activity>
            """
        }
        let project = { (tag: String, id: Int, code: String, finishB: String, extra: String) in
            """
            <\(tag)><ObjectId>\(id)</ObjectId><Id>\(code)</Id><Name>Hospital</Name><DataDate>2021-10-31T00:00:00</DataDate>
            <PlannedStartDate>2021-11-01T08:00:00</PlannedStartDate><ScheduledFinishDate>2021-11-12T16:59:00</ScheduledFinishDate>
            <ActivityDefaultCalendarObjectId>1</ActivityDefaultCalendarObjectId><CriticalActivityPathType>Critical Float</CriticalActivityPathType>
            <CriticalActivityFloatLimit>0</CriticalActivityFloatLimit>\(extra)
            <ScheduleOptions><RelationshipLagCalendar>24 Hour Calendar</RelationshipLagCalendar></ScheduleOptions>
            <WBS><ObjectId>20</ObjectId><ParentObjectId>\(id)</ParentObjectId><ProjectObjectId>\(id)</ProjectObjectId><Code>BLD</Code><Name>Building</Name><SequenceNumber>1</SequenceNumber>
            <UDF><TypeObjectId>71</TypeObjectId><TextValue>Frame</TextValue></UDF></WBS>
            \(activity(id + 1, "B", "Steel – frame", start: "2021-11-01T08:00:00", finish: finishB, longest: true,
                       extra: "<Code><TypeObjectId>50</TypeObjectId><ValueObjectId>51</ValueObjectId></Code><UDF><TypeObjectId>70</TypeObjectId><DoubleValue>12.5</DoubleValue></UDF><UDF><TypeObjectId>72</TypeObjectId><FinishDateValue>2022-03-31T16:59:00</FinishDateValue></UDF>"))
            \(activity(id + 2, "C", "Deck", start: "2021-11-08T08:00:00", finish: "2021-11-12T16:59:00", longest: true,
                       extra: "<PrimaryConstraintType>Finish On or Before</PrimaryConstraintType><PrimaryConstraintDate>2021-11-30T16:59:00</PrimaryConstraintDate>"))
            <Relationship><ObjectId>\(id + 50)</ObjectId><PredecessorActivityObjectId>\(id + 1)</PredecessorActivityObjectId><SuccessorActivityObjectId>\(id + 2)</SuccessorActivityObjectId><Type>Start to Start</Type><Lag>24</Lag></Relationship>
            <ResourceAssignment><ObjectId>\(id + 60)</ObjectId><ActivityObjectId>\(id + 1)</ActivityObjectId><ResourceObjectId>5</ResourceObjectId><RoleObjectId>9</RoleObjectId><ResourceCurveObjectId>3</ResourceCurveObjectId>
            <PlannedUnits>40</PlannedUnits><ActualRegularUnits>0</ActualRegularUnits><ActualOvertimeUnits>0</ActualOvertimeUnits><RemainingUnits>40</RemainingUnits><PlannedCost>2000</PlannedCost><ActualCost>0</ActualCost><RemainingCost>2000</RemainingCost>
            <RemainingStartDate>2021-11-01T08:00:00</RemainingStartDate><RemainingFinishDate>2021-11-05T16:59:00</RemainingFinishDate></ResourceAssignment>
            </\(tag)>
            """
        }
        return """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <APIBusinessObjects xmlns="http://xmlns.oracle.com/Primavera/P6/V19.12/API/BusinessObjects">
            <Calendar><ObjectId>1</ObjectId><Name>Standard 5 day</Name><IsDefault>true</IsDefault><HoursPerDay>8</HoursPerDay><HoursPerWeek>40</HoursPerWeek><Type>Global</Type>
            <StandardWorkWeek>\(week)</StandardWorkWeek>
            <HolidayOrExceptions>
            <HolidayOrException><Date>2021-12-27T00:00:00</Date><WorkTime><Start>00:00:00</Start><Finish>23:59:00</Finish></WorkTime></HolidayOrException>
            <HolidayOrException><Date>2021-12-28T00:00:00</Date><WorkTime><Start>08:00:00</Start><Finish>11:59:00</Finish></WorkTime></HolidayOrException>
            </HolidayOrExceptions></Calendar>
            <Role><ObjectId>9</ObjectId><Id>CARP</Id><Name>Carpenter</Name></Role>
            <Resource><ObjectId>5</ObjectId><Id>JOE</Id><Name>Joe</Name><ResourceType>Labor</ResourceType><CalendarObjectId>1</CalendarObjectId></Resource>
            <ResourceCurve><ObjectId>3</ObjectId><Name>Front loaded</Name><IsDefault>false</IsDefault><Values>\((0...20).map { "<Value\($0 * 5)>\(20 - $0)</Value\($0 * 5)>" }.joined())</Values></ResourceCurve>
            <ActivityCodeType><ObjectId>50</ObjectId><Name>Area</Name><Scope>Global</Scope></ActivityCodeType>
            <ActivityCode><ObjectId>51</ObjectId><CodeTypeObjectId>50</CodeTypeObjectId><CodeValue>L1</CodeValue><Description>Level 1</Description><SequenceNumber>1</SequenceNumber></ActivityCode>
            <UDFType><ObjectId>70</ObjectId><SubjectArea>Activity</SubjectArea><Title>Quantity</Title><DataType>Double</DataType></UDFType>
            <UDFType><ObjectId>71</ObjectId><SubjectArea>WBS</SubjectArea><Title>Package</Title><DataType>Text</DataType></UDFType>
            <UDFType><ObjectId>72</ObjectId><SubjectArea>Activity</SubjectArea><Title>Contract date</Title><DataType>Finish Date</DataType></UDFType>
            \(project("Project", 100, "P1", finishB, "<CurrentBaselineProjectObjectId>200</CurrentBaselineProjectObjectId>"))
            \(baseline ? project("BaselineProject", 200, "P1-BL", "2021-11-05T16:59:00", "<OriginalProjectObjectId>100</OriginalProjectObjectId>") : "")
            </APIBusinessObjects>
            """
    }

    @Test func readsAsASchedule() throws {
        let schedule = try Schedule(XerFile(data: Data(Self.xml().utf8)))
        #expect(schedule.version == "XML")
        #expect(schedule.projects.map(\.code) == ["P1"] && schedule.baselines.map(\.code) == ["P1-BL"])
        let project = schedule.projects[0]
        #expect(project.name == "Hospital" && project.dataDate?.dayText == "31 Oct 2021")
        #expect(project.lagCalendar == .twentyFourHour && project.criticalPath == .totalFloat(atMostHours: 0))
        #expect(project.wbsPath("20") == "BLD")
        #expect(schedule.userFields(of: "PROJWBS", id: "20")["Package"] == .text("Frame"))

        let b = try #require(project.activity(code: "B"))
        #expect(b.name == "Steel – frame" && b.type == .task && b.status == .notStarted && b.onLongestPath)
        #expect(b.originalDurationHours == 40 && b.finish?.description == "2021-11-05 16:59")
        #expect(b.primaryConstraint == nil)
        #expect(b.codes["Area"]?.value == "L1")
        #expect(b.userFields["Quantity"] == .number(12.5))
        #expect(b.userFields["Contract date"] == .date(XerDate("2022-03-31 16:59")!))
        #expect(project.activity(code: "C")?.primaryConstraint?.description == "Finish on or before 30 Nov 2021")

        let link = try #require(project.relationships.first)
        #expect(link.predecessorCode == "B" && link.type == .startToStart && link.lagHours == 24)

        let assignment = try #require(b.assignments.first)
        #expect(assignment.key == "JOE" && assignment.roleCode == "CARP" && assignment.curveName == "Front loaded")
        #expect(assignment.unitsAtCompletion == 40 && assignment.costAtCompletion == 2000)
        #expect(schedule.curves["3"]?.percentages.first == 20 && schedule.curves["3"]?.percentages.last == 0)
        #expect(project.resources["5"]?.calendarID == "1" && project.resources["5"]?.type == "RT_Labor")
    }

    @Test func theCalendarsWorkingTimeAndHolidays() throws {
        let project = try Schedule(XerFile(data: Data(Self.xml().utf8))).projects[0]
        let pattern = try #require(project.calendars["1"]?.pattern)
        // 08:00 to 11:59 and 13:00 to 16:59 in the XML are 08:00–12:00 and 13:00–17:00.
        #expect(pattern.week[1] == [480..<720, 780..<1020] && pattern.week[0].isEmpty)
        #expect(pattern.periods(onDay: XerDate("2021-12-27")!.dayNumber).isEmpty)
        #expect(pattern.periods(onDay: XerDate("2021-12-28")!.dayNumber) == [480..<720])
        #expect(project.workingDays(from: XerDate("2021-11-01 08:00")!, to: XerDate("2021-11-05 17:00")!) == 5)
    }

    @Test func comparedLikeAnyOtherExport() throws {
        let old = try Schedule(XerFile(data: Data(Self.xml().utf8)))
        let new = try Schedule(XerFile(data: Data(Self.xml(finishB: "2021-11-08T16:59:00").utf8)))
        let d = ProgrammeDiff(old: old.projects[0], new: new.projects[0])
        #expect(d.activitiesChanged.map(\.code) == ["B"])
        #expect(d.activitiesChanged[0].finishMoveWorkingDays == 1)
        #expect(d.longestPath.map(\.activity.code) == ["B", "C"])
        let variance = old.projects[0].variance(against: try #require(old.baseline(of: old.projects[0])))
        #expect(variance.map(\.finishDays) == [0, 0])
        // And it can be written out as XER.
        let xer = try Schedule(XerFile(data: XerWriter(XerFile(data: Data(Self.xml().utf8))).data()))
        #expect(xer.projects[0].activities.count == 2)
    }

    @Test func notP6() {
        #expect(throws: XerError.notXer) { try XerFile(data: Data("<html><body/></html>".utf8)) }
        #expect(throws: (any Error).self) { try XerFile(data: Data("<APIBusinessObjects><Project>".utf8)) }
    }
}
