import Foundation

/// The part of a diff worth reading first, chosen by fixed rules rather than judgement, so every line in it can be
/// traced to the two files and the same two files always give the same summary.
///
/// - The headline dates and the checks, all of them.
/// - The longest path to the finish in the new programme, activity by activity: what joined it, how far each moved,
///   and how much of that started there; and what left it.
/// - The critical path: everything that joined it, and what left it other than by finishing.
/// - Activities on the longest path (old or new) that **moved apart from their predecessors**: their finish moved
///   more, or less, than their predecessors pushed it (`ActivityChange.ownMoveDays`). That's where a delay to the
///   finish (or a gain) starts: in the activity's duration, its progress, a lag, a constraint, or new logic.
///   Everything downstream that only followed is left out, and so is what moved off the longest path, where float
///   takes it up; how many is counted.
/// - Activities **edited** rather than recalculated: a name, WBS, type, calendar, original duration, constraint, code,
///   user-defined field, resource or actual date changed. Float and remaining duration moving on their own are P6
///   rescheduling, and are left out.
/// - The same edit made to many activities at once (a calendar renamed, a code given to a whole area, a resource
///   loaded across the programme) once, with how many it was made to, rather than activity by activity.
/// - Logic changed at or next to the critical path, in either programme.
/// - Activities added and removed, calendars and resources changed; issues, risks, documents and WBS notes.
///
/// What it leaves out is counted, and all of it is still in the diff.
public struct DiffSummary: Sendable, Codable {
    public struct Options: Sendable {
        /// How many calendar days further (or less far) than its predecessors pushed it an activity's finish has to
        /// move to count as moving apart from them.
        public var apartFromPredecessorsDays: Double = 1
        /// How many activities the same edit has to be made to for it to be listed once, as made in bulk.
        public var bulkEditActivities: Int = 10
        public init() {}
    }

    public let old: ProjectSummary
    public let new: ProjectSummary
    public let dataDateMoveDays: Double?
    public let dataDateMoveWorkingDays: Double?
    public let finishMoveDays: Double?
    public let finishMoveWorkingDays: Double?
    public let checks: [Check]
    public let criticalJoined: [CriticalChange]
    /// Left the critical path other than by finishing.
    public let criticalLeft: [CriticalChange]
    /// How many left it by finishing.
    public let criticalCompleted: Int
    public let longestPath: [LongestPathEntry]
    public let longestPathLeft: [CriticalChange]
    public let longestPathTraced: Bool
    public let activitiesAdded: [ActivitySummary]
    public let activitiesRemoved: [ActivitySummary]
    /// On the longest path, and finish moved apart from its predecessors', with the finish and any edits.
    public let movedApart: [ActivityChange]
    /// Moved apart from their predecessors, off the longest path.
    public let movedApartElsewhere: Int
    /// Edited, but moved with the programme (or not at all), with only the edits that weren't made in bulk.
    public let edited: [ActivityChange]
    /// The same edit made to many activities, most activities first.
    public let editedInBulk: [BulkEdit]
    /// Changed activities in neither list.
    public let activitiesLeftOut: Int
    public let relationshipsAdded: [RelationshipSummary]
    public let relationshipsRemoved: [RelationshipSummary]
    public let relationshipsChanged: [RelationshipChange]
    /// Logic changes away from the critical path.
    public let relationshipsLeftOut: Int
    public let resourcesChanged: [ResourceChange]
    public let calendarsAdded: [String]
    public let calendarsRemoved: [String]
    public let calendarsChanged: [CalendarChange]
    /// Issues, risks, documents and WBS notes: all of them, as few programmes have many.
    public let recordsAdded: [RecordSummary]
    public let recordsRemoved: [RecordSummary]
    public let recordsChanged: [RecordChange]

    /// The changes someone makes, as opposed to the ones P6 works out when it schedules.
    static let edits: Set<ActivityField> = [
        .name, .wbs, .type, .calendar, .originalDuration, .primaryConstraint, .secondaryConstraint, .activityCode,
        .userField, .resource, .resourceRole, .resourceCurve, .actualStart, .actualFinish, .note, .expense,
    ]

    public init(_ diff: ProgrammeDiff, options: Options = Options()) {
        old = diff.old
        new = diff.new
        dataDateMoveDays = diff.dataDateMoveDays
        dataDateMoveWorkingDays = diff.dataDateMoveWorkingDays
        finishMoveDays = diff.finishMoveDays
        finishMoveWorkingDays = diff.finishMoveWorkingDays
        checks = diff.checks
        criticalJoined = diff.criticalJoined
        criticalLeft = diff.criticalLeft.filter { $0.reason != .completed }
        criticalCompleted = diff.criticalLeft.count - criticalLeft.count
        longestPath = diff.longestPath
        longestPathLeft = diff.longestPathLeft
        longestPathTraced = diff.longestPathTraced
        let onPath = Set(diff.longestPath.map(\.activity.code)).union(diff.longestPathLeft.map(\.activity.code))
        activitiesAdded = diff.activitiesAdded
        activitiesRemoved = diff.activitiesRemoved

        // Edits made to many activities alike are listed once.
        var bulk: [BulkEdit.Key: (activities: Int, units: Double)] = [:]
        for change in diff.activitiesChanged {
            for key in Set(change.changes.compactMap(BulkEdit.Key.init)) {
                let units = change.changes.filter { BulkEdit.Key($0) == key }.reduce(0) { $0 + ($1.units ?? 0) }
                bulk[key, default: (0, 0)].activities += 1
                bulk[key, default: (0, 0)].units += units
            }
        }
        bulk = bulk.filter { $0.value.activities >= options.bulkEditActivities }
        editedInBulk = bulk.map { BulkEdit(key: $0.key, activities: $0.value.activities, units: $0.value.units) }
            .sorted { $0.activities != $1.activities ? $0.activities > $1.activities : $0.sortText < $1.sortText }

        var movedApart: [ActivityChange] = []
        var movedApartElsewhere = 0
        var edited: [ActivityChange] = []
        for change in diff.activitiesChanged {
            let edits = change.changes.filter { c in
                Self.edits.contains(c.field) && !(BulkEdit.Key(c).map { bulk[$0] != nil } ?? false)
            }
            let apart = change.ownMoveDays.map { abs($0) >= options.apartFromPredecessorsDays } ?? false
            if apart, !onPath.contains(change.code) { movedApartElsewhere += 1 }
            if apart, onPath.contains(change.code) {
                let kept = change.changes.filter { $0.field == .finish || Self.edits.contains($0.field) }
                movedApart.append(change.keeping(kept))
            } else if !edits.isEmpty {
                edited.append(change.keeping(edits))
            }
        }
        // Critical first, then furthest apart from their predecessors, whichever way.
        movedApart.sort {
            if $0.critical != $1.critical { return $0.critical }
            let a = abs($0.ownMoveDays ?? 0), b = abs($1.ownMoveDays ?? 0)
            return a != b ? a > b : $0.code.localizedStandardCompare($1.code) == .orderedAscending
        }
        self.movedApart = movedApart
        self.movedApartElsewhere = movedApartElsewhere
        self.edited = edited
        activitiesLeftOut = diff.activitiesChanged.count - movedApart.count - edited.count

        relationshipsAdded = diff.relationshipsAdded.filter(\.touchesCriticalPath)
        relationshipsRemoved = diff.relationshipsRemoved.filter(\.touchesCriticalPath)
        relationshipsChanged = diff.relationshipsChanged.filter { $0.new.touchesCriticalPath || $0.old.touchesCriticalPath }
        relationshipsLeftOut = diff.relationshipsAdded.count + diff.relationshipsRemoved.count
            + diff.relationshipsChanged.count - relationshipsAdded.count - relationshipsRemoved.count
            - relationshipsChanged.count
        resourcesChanged = diff.resourcesChanged
        calendarsAdded = diff.calendarsAdded
        calendarsRemoved = diff.calendarsRemoved
        calendarsChanged = diff.calendarsChanged
        recordsAdded = diff.recordsAdded
        recordsRemoved = diff.recordsRemoved
        recordsChanged = diff.recordsChanged
    }

    /// The summary as a Markdown report, each list stopping after `limit` entries (nil for all).
    public func markdown(limit: Int? = 50) -> String {
        var sections = ReportSections(
            title: "Programme comparison: summary", old: old, new: new,
            dataDateMove: (dataDateMoveDays, dataDateMoveWorkingDays), finishMove: (finishMoveDays, finishMoveWorkingDays),
            checks: checks, criticalJoined: criticalJoined, criticalLeft: criticalLeft,
            criticalNote: criticalCompleted == 0 ? nil
                : "Not counting \(Format.count(criticalCompleted, "activity", "activities")) that left it by finishing.",
            activitiesAdded: activitiesAdded, activitiesRemoved: activitiesRemoved,
            relationshipsAdded: relationshipsAdded, relationshipsRemoved: relationshipsRemoved,
            relationshipsChanged: relationshipsChanged,
            logicNote: "Logic changes at the critical path (an end critical in either programme)"
                + (relationshipsLeftOut == 0 ? "." : "; \(Format.grouped(relationshipsLeftOut)) elsewhere are left out."),
            resourcesChanged: resourcesChanged, calendarsAdded: calendarsAdded,
            calendarsRemoved: calendarsRemoved, calendarsChanged: calendarsChanged)
        sections.changed = [
            ("Moved apart from its predecessors", "On the longest path (old or new), with a finish that moved more, or "
                + "less, than its predecessors pushed it: where a delay to the finish, or a gain, starts. \"Own\" is the "
                + "part of the move that started here."
                + (movedApartElsewhere == 0 ? "" : " \(Format.count(movedApartElsewhere, "activity", "activities")) "
                    + "off the longest path moved apart from their predecessors too, and are in the full comparison."),
             movedApart),
            ("Edited", "Changed by hand rather than by rescheduling"
                + (editedInBulk.isEmpty ? "." : ", other than by the edits made in bulk below."), edited),
        ]
        sections.editedInBulk = editedInBulk
        sections.records = (recordsAdded, recordsRemoved, recordsChanged)
        if activitiesLeftOut > 0 {
            sections.leftOut = "\(Format.count(activitiesLeftOut, "other activity", "other activities")) changed, but "
                + "not where a delay to the finish starts, and not by hand"
                + (editedInBulk.isEmpty ? "" : " other than in bulk") + "; they are in the full comparison."
        }
        sections.longestPath = longestPath
        sections.longestPathLeft = longestPathLeft
        sections.longestPathTraced = longestPathTraced
        return sections.markdown(limit: limit)
    }

    public func json() throws -> Data { try ReportText.json(self) }
}

extension ProgrammeDiff {
    /// The part of the diff worth reading first: see `DiffSummary`.
    public func summary(options: DiffSummary.Options = DiffSummary.Options()) -> DiffSummary {
        DiffSummary(self, options: options)
    }
}

extension ActivityChange {
    func keeping(_ changes: [FieldChange]) -> ActivityChange {
        ActivityChange(code: code, name: name, critical: critical, finishMoveDays: finishMoveDays,
                       finishMoveWorkingDays: finishMoveWorkingDays, ownMoveDays: ownMoveDays, changes: changes)
    }
}

/// The same edit made to many activities: a calendar renamed or swapped, a code value set across an area, a WBS node
/// renamed, or a resource loaded onto, taken off or re-estimated across many activities.
public struct BulkEdit: Sendable, Codable, Hashable {
    public let field: ActivityField
    /// The code, user-defined field or resource it's to.
    public let detail: String?
    /// For a resource or expense: "added", "removed" or "units changed" (cost, for an expense); otherwise nil, and
    /// the edit is `old` to `new`.
    public let resourceChange: String?
    public let old: String?
    public let new: String?
    public let activities: Int
    /// For a resource, the units it adds up to across them; for an expense, the cost.
    public let units: Double?

    struct Key: Hashable {
        var field: ActivityField
        var detail: String?
        var old: String?
        var new: String?
        var resourceChange: String?

        /// Resources are grouped by which way they changed, as their units differ from activity to activity;
        /// everything else by what it changed from and to. Names, durations and actual dates aren't grouped.
        init?(_ change: FieldChange) {
            guard DiffSummary.edits.contains(change.field),
                  ![.name, .originalDuration, .actualStart, .actualFinish].contains(change.field) else { return nil }
            field = change.field
            detail = change.detail
            if change.field == .resource || change.field == .expense {
                resourceChange = change.old == nil ? "added" : change.new == nil ? "removed" : change.field == .expense ? "cost changed" : "units changed"
            } else {
                old = change.old
                new = change.new
            }
        }
    }

    init(key: Key, activities: Int, units: Double) {
        field = key.field
        detail = key.detail
        resourceChange = key.resourceChange
        old = key.old
        new = key.new
        self.activities = activities
        self.units = key.field == .resource || key.field == .expense ? units : nil
    }

    var sortText: String { [field.rawValue, detail ?? "", resourceChange ?? "", old ?? "", new ?? ""].joined(separator: "|") }
}
