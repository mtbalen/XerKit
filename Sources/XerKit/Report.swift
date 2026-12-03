import Foundation

extension ProgrammeDiff {
    /// The diff as a Markdown report: the headline dates, the checks, the critical path, then every change.
    /// Each list stops after `limit` entries (nil for all), saying how many more there are. For a programme of any
    /// size, `summary().markdown()` is the one to read.
    public func markdown(limit: Int? = 50) -> String {
        var sections = ReportSections(
            title: "Programme comparison", old: old, new: new,
            dataDateMove: (dataDateMoveDays, dataDateMoveWorkingDays), finishMove: (finishMoveDays, finishMoveWorkingDays),
            checks: checks, criticalJoined: criticalJoined, criticalLeft: criticalLeft,
            activitiesAdded: activitiesAdded, activitiesRemoved: activitiesRemoved,
            relationshipsAdded: relationshipsAdded, relationshipsRemoved: relationshipsRemoved,
            relationshipsChanged: relationshipsChanged, resourcesChanged: resourcesChanged,
            calendarsAdded: calendarsAdded, calendarsRemoved: calendarsRemoved, calendarsChanged: calendarsChanged)
        sections.longestPath = longestPath
        sections.longestPathLeft = longestPathLeft
        sections.longestPathTraced = longestPathTraced
        sections.records = (recordsAdded, recordsRemoved, recordsChanged)
        sections.changed = [("Activities changed", "Critical activities first, then by how far their finish moved.",
                             activitiesChanged)]
        return sections.markdown(limit: limit)
    }

    /// The diff as JSON, every change included.
    public func json() throws -> Data { try ReportText.json(self) }
}

/// What a report is made of, so the full report and the summary are written the same way.
struct ReportSections {
    var title: String
    var old: ProjectSummary
    var new: ProjectSummary
    var dataDateMove: (Double?, Double?)
    var finishMove: (Double?, Double?)
    var checks: [Check]
    var criticalJoined: [CriticalChange]
    var criticalLeft: [CriticalChange]
    var criticalNote: String?
    var longestPath: [LongestPathEntry] = []
    var longestPathLeft: [CriticalChange] = []
    var longestPathTraced = false
    var activitiesAdded: [ActivitySummary]
    var activitiesRemoved: [ActivitySummary]
    var changed: [(title: String, note: String, changes: [ActivityChange])] = []
    var relationshipsAdded: [RelationshipSummary]
    var relationshipsRemoved: [RelationshipSummary]
    var relationshipsChanged: [RelationshipChange]
    var logicNote: String?
    var resourcesChanged: [ResourceChange]
    var calendarsAdded: [String]
    var calendarsRemoved: [String]
    var calendarsChanged: [CalendarChange]
    var leftOut: String?
    var editedInBulk: [BulkEdit] = []
    var records: (added: [RecordSummary], removed: [RecordSummary], changed: [RecordChange]) = ([], [], [])

    init(title: String, old: ProjectSummary, new: ProjectSummary, dataDateMove: (Double?, Double?),
         finishMove: (Double?, Double?), checks: [Check], criticalJoined: [CriticalChange],
         criticalLeft: [CriticalChange], criticalNote: String? = nil, activitiesAdded: [ActivitySummary],
         activitiesRemoved: [ActivitySummary], relationshipsAdded: [RelationshipSummary],
         relationshipsRemoved: [RelationshipSummary], relationshipsChanged: [RelationshipChange],
         logicNote: String? = nil, resourcesChanged: [ResourceChange], calendarsAdded: [String],
         calendarsRemoved: [String], calendarsChanged: [CalendarChange]) {
        self.title = title
        self.old = old
        self.new = new
        self.dataDateMove = dataDateMove
        self.finishMove = finishMove
        self.checks = checks
        self.criticalJoined = criticalJoined
        self.criticalLeft = criticalLeft
        self.criticalNote = criticalNote
        self.activitiesAdded = activitiesAdded
        self.activitiesRemoved = activitiesRemoved
        self.relationshipsAdded = relationshipsAdded
        self.relationshipsRemoved = relationshipsRemoved
        self.relationshipsChanged = relationshipsChanged
        self.logicNote = logicNote
        self.resourcesChanged = resourcesChanged
        self.calendarsAdded = calendarsAdded
        self.calendarsRemoved = calendarsRemoved
        self.calendarsChanged = calendarsChanged
    }

    func markdown(limit: Int?) -> String {
        typealias T = ReportText
        var out: [String] = []
        func line(_ text: String = "") { out.append(text) }
        func table(_ header: [String], _ rows: [[String]]) {
            line("| " + header.joined(separator: " | ") + " |")
            line("|" + String(repeating: " --- |", count: header.count))
            let shown = limit.map { Array(rows.prefix($0)) } ?? rows
            for row in shown { line("| " + row.map(T.cell).joined(separator: " | ") + " |") }
            if shown.count < rows.count { line(); line("…and \(Format.grouped(rows.count - shown.count)) more.") }
            line()
        }
        func section(_ title: String, _ count: Int, note: String? = nil) -> Bool {
            line("## \(title) (\(Format.grouped(count)))")
            line()
            if let note { line(note); line() }
            if count == 0 { line("None."); line() }
            return count > 0
        }

        line("# \(title)")
        line()
        table(["", "Old", "New", "Change"], [
            ["Project", T.projectTitle(old), T.projectTitle(new), ""],
            ["Data date", T.day(old.dataDate), T.day(new.dataDate), T.moved(dataDateMove.0, dataDateMove.1)],
            ["Finish", T.day(old.finish), T.day(new.finish), T.moved(finishMove.0, finishMove.1)],
            ["Activities", Format.grouped(old.activities), Format.grouped(new.activities), T.signed(new.activities - old.activities)],
            ["Relationships", Format.grouped(old.relationships), Format.grouped(new.relationships),
             T.signed(new.relationships - old.relationships)],
            ["Critical activities", Format.grouped(old.critical), Format.grouped(new.critical), T.signed(new.critical - old.critical)],
        ])
        if old.criticalPath != new.criticalPath {
            line("Critical means \(old.criticalPath) in the old programme and \(new.criticalPath) in the new.")
        } else {
            line("Critical means \(new.criticalPath), as both programmes define it.")
        }
        line()

        if section("Things to check", checks.count) {
            for check in checks {
                let few = check.activities.prefix(limit ?? .max)
                var text = "- " + check.message
                if !few.isEmpty {
                    text += " " + few.map { "`\($0)`" }.joined(separator: ", ")
                    if few.count < check.activities.count { text += " and \(check.activities.count - few.count) more" }
                }
                line(text)
            }
            line()
        }

        if section("Longest path", longestPath.count,
                   note: "The new programme's longest path to the finish, in order of start"
                       + (longestPathTraced ? ", traced through the links that drive, as the export marks none." : ", as P6 marked it.")
                       + " \"Own\" is the part of each finish's move that started at the activity.") {
            table(["Activity", "Name", "Start", "Finish", "Moved", "Own", "Note", "Changes"], longestPath.map { entry in
                let a = entry.activity
                let note = entry.added ? "added" : entry.wasOnPath ? "" : "joined"
                let edits = entry.changes.filter { DiffSummary.edits.contains($0.field) }
                return [a.code, a.name, T.day(a.start), T.day(a.finish), entry.finishMoveDays.map(Format.signedDays) ?? "",
                        entry.ownMoveDays.map { abs($0) < 0.005 ? "" : Format.signedDays($0) } ?? "", note,
                        edits.map(T.describe).joined(separator: "; ")]
            })
        }
        if !longestPathLeft.isEmpty, section("Left the longest path", longestPathLeft.count) {
            table(["Activity", "Name", "Start", "Finish", "Float", "Note"], longestPathLeft.map { change in
                let a = change.activity
                return [a.code, a.name, T.day(a.start), T.day(a.finish), a.totalFloatDays.map(Format.days) ?? "",
                        change.reason?.rawValue ?? ""]
            })
        }

        let activityHeader = ["Activity", "Name", "Start", "Finish", "Float", "Note"]
        func activityRow(_ change: CriticalChange) -> [String] {
            let a = change.activity
            return [a.code, a.name, T.day(a.start), T.day(a.finish), a.totalFloatDays.map(Format.days) ?? "",
                    change.reason?.rawValue ?? ""]
        }
        if section("Joined the critical path", criticalJoined.count) {
            table(activityHeader, criticalJoined.map(activityRow))
        }
        if section("Left the critical path", criticalLeft.count, note: criticalNote) {
            table(activityHeader, criticalLeft.map(activityRow))
        }

        let summaryHeader = ["Activity", "Name", "Status", "Start", "Finish", "Original duration"]
        func summaryRow(_ a: ActivitySummary) -> [String] {
            [a.code, a.name, a.status, T.day(a.start), T.day(a.finish), a.originalDurationDays.map(Format.days) ?? ""]
        }
        if section("Activities added", activitiesAdded.count) { table(summaryHeader, activitiesAdded.map(summaryRow)) }
        if section("Activities removed", activitiesRemoved.count) { table(summaryHeader, activitiesRemoved.map(summaryRow)) }
        for group in changed where section(group.title, group.changes.count, note: group.note) {
            table(["Activity", "Name", "Critical", "Own", "Changes"], group.changes.map { change in
                [change.code, change.name, change.critical ? "yes" : "",
                 change.ownMoveDays.map { abs($0) < 0.005 ? "" : Format.signedDays($0) } ?? "",
                 change.changes.map(T.describe).joined(separator: "; ")]
            })
        }

        if !editedInBulk.isEmpty, section("Edited in bulk", editedInBulk.count,
                                          note: "The same edit made to many activities, listed once.") {
            table(["Field", "Of", "Change", "Activities", "Units"], editedInBulk.map { e in
                let change = e.resourceChange ?? "\(e.old ?? "none") → \(e.new ?? "none")"
                return [e.field.label, e.detail ?? "", change, Format.grouped(e.activities),
                        e.units.map(T.signedNumber) ?? ""]
            })
        }

        func link(_ r: RelationshipSummary) -> String {
            "\(r.type)" + (r.lagDays == 0 ? "" : " " + Format.signedDays(r.lagDays)) + (r.external ? " (external)" : "")
        }
        let logicHeader = ["Predecessor", "Successor", "Link"]
        if let logicNote { line(logicNote); line() }
        if section("Relationships added", relationshipsAdded.count) {
            table(logicHeader, relationshipsAdded.map { [$0.predecessor, $0.successor, link($0)] })
        }
        if section("Relationships removed", relationshipsRemoved.count) {
            table(logicHeader, relationshipsRemoved.map { [$0.predecessor, $0.successor, link($0)] })
        }
        if section("Relationships changed", relationshipsChanged.count) {
            table(["Predecessor", "Successor", "Old", "New"],
                  relationshipsChanged.map { [$0.new.predecessor, $0.new.successor, link($0.old), link($0.new)] })
        }

        if section("Resources changed", resourcesChanged.count,
                   note: resourcesChanged.isEmpty ? nil
                       : "Units and cost at completion (actual plus remaining) across the project.") {
            table(["Resource", "Name", "Old units", "New units", "Change", "Old cost", "New cost"],
                  resourcesChanged.map { r in
                      [r.code, r.name, Format.number(r.oldUnits), Format.number(r.newUnits),
                       T.signedNumber((r.newUnits ?? 0) - (r.oldUnits ?? 0)), Format.number(r.oldCost),
                       Format.number(r.newCost)]
                  })
        }

        let recordCount = records.added.count + records.removed.count + records.changed.count
        if recordCount > 0, section("Issues, risks, documents and WBS notes", recordCount) {
            func what(_ r: RecordSummary) -> String {
                r.name + (r.status.map { " (\($0))" } ?? "")
                    + (r.activities.isEmpty ? "" : "; on " + r.activities.joined(separator: ", "))
            }
            table(["Kind", "Item", "Change"],
                  records.added.map { [$0.kind.label, $0.key, "Added: " + what($0)] }
                  + records.removed.map { [$0.kind.label, $0.key, "Removed: " + what($0)] }
                  + records.changed.map { [$0.record.kind.label, $0.record.key, $0.changes.joined(separator: "; ")] })
        }

        let calendarCount = calendarsAdded.count + calendarsRemoved.count + calendarsChanged.count
        if section("Calendars", calendarCount) {
            for name in calendarsAdded { line("- Added: \(name)") }
            for name in calendarsRemoved { line("- Removed: \(name)") }
            for change in calendarsChanged { line("- \(change.name): " + change.changes.joined(separator: "; ")) }
            line()
        }

        if let leftOut { line(leftOut); line() }
        line("Activities are matched by Activity ID and relationships by the activities at their ends. Dates moving "
             + "are in calendar days (d) and working days on the activity's calendar (wd); durations, float and lags "
             + "in working days.")
        return out.joined(separator: "\n") + "\n"
    }
}

/// The small pieces of text reports are written with.
enum ReportText {
    static func describe(_ change: FieldChange) -> String {
        func shown(_ text: String) -> String {
            if change.field.isDate { return XerDate(text)?.dayText ?? text }
            guard change.field == .note else { return text }
            // A note can run to pages: its first lines stand for it, in quotes.
            let line = text.replacingOccurrences(of: "\n", with: " / ")
            return "\"" + (line.count > 120 ? line.prefix(117) + "…" : line) + "\""
        }
        let before = change.old.map(shown) ?? "none"
        let after = change.new.map(shown) ?? "none"
        let label = change.detail.map { "\(change.field.label) \($0)" } ?? change.field.label
        var text = "\(label) \(before) → \(after)"
        if change.field.isDate, change.days != nil {
            text += " (\(moved(change.days, change.workingDays)))"
        } else if let days = change.days, days != 0 {
            text += " (\(Format.signedDays(days)))"
        } else if let units = change.units, units != 0 {
            text += " (\(signedNumber(units)))"
        }
        return text
    }

    static func projectTitle(_ project: ProjectSummary) -> String {
        project.name.map { "\(project.code): \($0)" } ?? project.code
    }

    static func day(_ date: XerDate?) -> String { date?.dayText ?? "" }

    /// "+8d, +6wd": a move in calendar days, and in working days when the calendar could be read.
    static func moved(_ days: Double?, _ workingDays: Double?) -> String {
        guard let days else { return "" }
        guard let workingDays else { return Format.signedDays(days) }
        return Format.signedDays(days) + ", " + Format.signedDays(workingDays).replacingOccurrences(of: "d", with: "wd")
    }

    static func signedNumber(_ n: Double) -> String {
        let rounded = (n * 100).rounded() / 100
        return rounded == 0 ? "0" : (rounded > 0 ? "+" : "−") + Format.number(abs(rounded))
    }

    static func signed(_ n: Int) -> String { n == 0 ? "0" : (n > 0 ? "+" : "") + Format.grouped(n) }

    /// Text safe inside a Markdown table cell.
    static func cell(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
    }

    static func json(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
}
