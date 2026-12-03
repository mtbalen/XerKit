import Foundation

/// What changed between two versions of a programme: its dates, its activities, its logic, its calendars and its
/// critical path, with the changes a delay expert would want to look at first gathered as checks.
///
/// Activities are matched by Activity ID, and relationships by the Activity IDs at their ends, since P6's own
/// internal ids are renumbered when a programme is copied or imported; activity codes by their names, resources by
/// their Resource IDs. Durations, float and lags are in working days on the activity's calendar (as P6 shows them);
/// dates moving are in calendar days and, where the calendar can be read, in working days on the activity's calendar
/// in the new programme (the project's default calendar for the data date and the finish).
public struct ProgrammeDiff: Sendable, Codable {
    public struct Options: Sendable {
        /// Start and finish moves smaller than this many calendar days are left out (0 keeps every move).
        public var minimumMoveDays: Double = 0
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
    public let criticalLeft: [CriticalChange]
    /// The new programme's longest path, in order of start (see `Project.longestPath`).
    public let longestPath: [LongestPathEntry]
    /// On the old programme's longest path and not the new's.
    public let longestPathLeft: [CriticalChange]
    /// The longest path was traced (in either programme), as the export marked none.
    public let longestPathTraced: Bool
    public let activitiesAdded: [ActivitySummary]
    public let activitiesRemoved: [ActivitySummary]
    public let activitiesChanged: [ActivityChange]
    public let relationshipsAdded: [RelationshipSummary]
    public let relationshipsRemoved: [RelationshipSummary]
    public let relationshipsChanged: [RelationshipChange]
    public let calendarsAdded: [String]
    public let calendarsRemoved: [String]
    public let calendarsChanged: [CalendarChange]
    /// Resources whose units or cost at completion, over the whole project, changed.
    public let resourcesChanged: [ResourceChange]
    /// Issues, risks, documents and WBS notebook entries added, removed and changed.
    public let recordsAdded: [RecordSummary]
    public let recordsRemoved: [RecordSummary]
    public let recordsChanged: [RecordChange]

    public init(old: Project, new: Project, options: Options = Options()) {
        self.old = ProjectSummary(old)
        self.new = ProjectSummary(new)
        dataDateMoveDays = Self.move(old.dataDate, new.dataDate)
        finishMoveDays = Self.move(old.scheduledFinish, new.scheduledFinish)
        dataDateMoveWorkingDays = Self.working(old.dataDate, new.dataDate, in: new)
        finishMoveWorkingDays = Self.working(old.scheduledFinish, new.scheduledFinish, in: new)

        // Activities.
        var added: [ActivitySummary] = []
        var removed: [ActivitySummary] = []
        var changed: [ActivityChange] = []
        var matched: [(old: Activity, new: Activity)] = []
        for activity in new.activities where old.activity(code: activity.code) == nil {
            added.append(ActivitySummary(activity, in: new))
        }
        for activity in old.activities {
            if let now = new.activity(code: activity.code) {
                matched.append((activity, now))
            } else {
                removed.append(ActivitySummary(activity, in: old))
            }
        }
        let ownMoves = Self.ownMoves(matched, old: old, new: new)
        for pair in matched {
            let fields = Self.changes(pair.old, in: old, pair.new, in: new, options)
            if !fields.isEmpty {
                changed.append(ActivityChange(
                    code: pair.new.code, name: pair.new.name, critical: new.isCritical(pair.new),
                    finishMoveDays: Self.move(pair.old.finish, pair.new.finish),
                    finishMoveWorkingDays: Self.working(pair.old.finish, pair.new.finish, in: new, for: pair.new),
                    ownMoveDays: ownMoves[pair.new.code], changes: fields))
            }
        }
        // The critical activities first, then the furthest moved, so the top of the list is what matters most.
        changed.sort {
            if $0.critical != $1.critical { return $0.critical }
            let a = abs($0.finishMoveDays ?? 0), b = abs($1.finishMoveDays ?? 0)
            return a != b ? a > b : $0.code.localizedStandardCompare($1.code) == .orderedAscending
        }
        activitiesAdded = added.sorted(by: Self.byStart)
        activitiesRemoved = removed.sorted(by: Self.byStart)
        activitiesChanged = changed

        // The critical path.
        let oldCritical = Set(old.criticalActivities.map(\.code))
        let newCritical = Set(new.criticalActivities.map(\.code))
        criticalJoined = new.criticalActivities.filter { !oldCritical.contains($0.code) }.map { activity in
            CriticalChange(ActivitySummary(activity, in: new),
                           reason: old.activity(code: activity.code) == nil ? .added : nil)
        }.sorted { Self.byStart($0.activity, $1.activity) }
        criticalLeft = old.criticalActivities.filter { !newCritical.contains($0.code) }.map { activity in
            guard let now = new.activity(code: activity.code) else {
                return CriticalChange(ActivitySummary(activity, in: old), reason: .removed)
            }
            return CriticalChange(ActivitySummary(now, in: new), reason: now.status == .completed ? .completed : nil)
        }.sorted { Self.byStart($0.activity, $1.activity) }

        // The longest path.
        let oldPath = old.longestPath, newPath = new.longestPath
        let oldPathCodes = Set(oldPath.map(\.code)), newPathCodes = Set(newPath.map(\.code))
        let changes = Dictionary(changed.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
        longestPath = newPath.map { activity in
            let before = old.activity(code: activity.code)
            return LongestPathEntry(
                activity: ActivitySummary(activity, in: new), wasOnPath: oldPathCodes.contains(activity.code),
                added: before == nil, finishMoveDays: Self.move(before?.finish, activity.finish),
                ownMoveDays: ownMoves[activity.code], changes: changes[activity.code]?.changes ?? [])
        }
        longestPathLeft = oldPath.filter { !newPathCodes.contains($0.code) }.map { activity in
            guard let now = new.activity(code: activity.code) else {
                return CriticalChange(ActivitySummary(activity, in: old), reason: .removed)
            }
            return CriticalChange(ActivitySummary(now, in: new), reason: now.status == .completed ? .completed : nil)
        }
        longestPathTraced = old.longestPathIsTraced || new.longestPathIsTraced

        // Logic.
        let (relationshipsAdded, relationshipsRemoved, relationshipsChanged) =
            Self.logic(old, new, critical: oldCritical.union(newCritical))
        self.relationshipsAdded = relationshipsAdded
        self.relationshipsRemoved = relationshipsRemoved
        self.relationshipsChanged = relationshipsChanged

        // Calendars, by name, as their ids differ between databases; of two with one name, the first by id.
        func byName(_ project: Project) -> [String: WorkCalendar] {
            let ordered = project.calendars.sorted { ($0.key.count, $0.key) < ($1.key.count, $1.key) }
            return Dictionary(ordered.map { ($0.value.name, $0.value) }, uniquingKeysWith: { a, _ in a })
        }
        let oldCalendars = byName(old), newCalendars = byName(new)
        calendarsAdded = newCalendars.keys.filter { oldCalendars[$0] == nil }.sorted()
        calendarsRemoved = oldCalendars.keys.filter { newCalendars[$0] == nil }.sorted()
        calendarsChanged = oldCalendars.keys.sorted().compactMap { name in
            guard let before = oldCalendars[name], let after = newCalendars[name] else { return nil }
            var what: [String] = []
            if before.hoursPerDay != after.hoursPerDay {
                what.append("hours a day \(Format.number(before.hoursPerDay)) → \(Format.number(after.hoursPerDay))")
            }
            if before.hoursPerWeek != after.hoursPerWeek {
                what.append("hours a week \(Format.number(before.hoursPerWeek)) → \(Format.number(after.hoursPerWeek))")
            }
            // The working pattern decides, when both read, since P6 XML and XER write the same calendar differently.
            let differs = if let p = before.pattern, let q = after.pattern { p != q }
                else { Self.normalised(before.definition) != Self.normalised(after.definition) }
            if differs {
                what.append("working times or holidays changed")
            }
            return what.isEmpty ? nil : CalendarChange(name: name, changes: what)
        }

        resourcesChanged = Self.resources(old, new)
        (recordsAdded, recordsRemoved, recordsChanged) = Self.records(old, new)

        checks = Self.checks(old, new, matched: matched, removed: removed, changed: changed,
                             relationshipsAdded: relationshipsAdded, relationshipsRemoved: relationshipsRemoved,
                             relationshipsChanged: relationshipsChanged, calendarsChanged: calendarsChanged)
    }

    static func move(_ from: XerDate?, _ to: XerDate?) -> Double? {
        guard let from, let to else { return nil }
        return to.days(since: from)
    }

    /// How far each activity's finish moved beyond what its predecessors pushed it: its finish's move less the
    /// largest move among the predecessors that drive it in the new programme (their finish, through a finish-to-start
    /// or finish-to-finish link; their start, through a start-to-start or start-to-finish one). What's left came from
    /// the activity itself: its duration, its progress, a lag, a constraint, or logic that's new. An activity that no
    /// predecessor drives keeps all of its move.
    static func ownMoves(_ matched: [(old: Activity, new: Activity)], old: Project, new: Project) -> [String: Double] {
        var starts: [String: Double] = [:], finishes: [String: Double] = [:]
        for pair in matched {
            starts[pair.new.code] = move(pair.old.start, pair.new.start)
            finishes[pair.new.code] = move(pair.old.finish, pair.new.finish)
        }
        var pushes: [String: Double] = [:]
        for relationship in new.relationships {
            let byStart = relationship.type == .startToStart || relationship.type == .startToFinish
            guard let push = (byStart ? starts : finishes)[relationship.predecessorCode],
                  new.drives(relationship) else { continue }
            pushes[relationship.successorCode] = max(pushes[relationship.successorCode] ?? push, push)
        }
        var own: [String: Double] = [:]
        for (code, finish) in finishes { own[code] = finish - (pushes[code] ?? 0) }
        return own
    }

    static func working(_ from: XerDate?, _ to: XerDate?, in project: Project, for activity: Activity? = nil) -> Double? {
        guard let from, let to else { return nil }
        return project.workingDays(from: from, to: to, calendar: activity?.calendarID)
    }

    static func byStart(_ a: ActivitySummary, _ b: ActivitySummary) -> Bool {
        switch (a.start, b.start) {
        case let (x?, y?) where x != y: x < y
        case (nil, _?): false
        case (_?, nil): true
        default: a.code.localizedStandardCompare(b.code) == .orderedAscending
        }
    }

    /// P6 rewrites a calendar's definition in its own order, with line ends that vary by machine.
    static func normalised(_ definition: String) -> String {
        String(definition.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) && $0 != "\u{7F}" })
    }
}

// MARK: - Activities

extension ProgrammeDiff {
    static func changes(_ a: Activity, in old: Project, _ b: Activity, in new: Project, _ options: Options) -> [FieldChange] {
        var changes: [FieldChange] = []
        let oldDay = old.hoursPerDay(for: a), newDay = new.hoursPerDay(for: b)

        func text(_ field: ActivityField, _ before: String?, _ after: String?) {
            if before != after { changes.append(FieldChange(field: field, old: before, new: after, days: nil)) }
        }
        func duration(_ field: ActivityField, _ before: Double?, _ after: Double?) {
            let x = before.map { $0 / oldDay }, y = after.map { $0 / newDay }
            guard Format.roundedDays(x) != Format.roundedDays(y) else { return }
            changes.append(FieldChange(field: field, old: x.map(Format.days), new: y.map(Format.days),
                                       days: x.flatMap { x in y.map { $0 - x } }))
        }
        func date(_ field: ActivityField, _ before: XerDate?, _ after: XerDate?, threshold: Double) {
            guard before != after else { return }
            let delta = move(before, after)
            if let delta, abs(delta) < max(threshold, 1.0 / 1440) { return }
            changes.append(FieldChange(field: field, old: before?.description, new: after?.description, days: delta,
                                       workingDays: working(before, after, in: new, for: b)))
        }

        text(.name, a.name, b.name)
        text(.wbs, old.wbsPath(a.wbsID), new.wbsPath(b.wbsID))
        text(.type, a.type.label, b.type.label)
        text(.calendar, old.calendarName(a.calendarID), new.calendarName(b.calendarID))
        text(.status, a.status.label, b.status.label)
        duration(.originalDuration, a.originalDurationHours, b.originalDurationHours)
        if !(a.status == .completed && b.status == .completed) {
            duration(.remainingDuration, a.remainingDurationHours, b.remainingDurationHours)
        }
        date(.start, a.start, b.start, threshold: options.minimumMoveDays)
        date(.finish, a.finish, b.finish, threshold: options.minimumMoveDays)
        // An actual date already reported that is later changed or taken away: progress rewritten after the event.
        if a.actualStart != nil { date(.actualStart, a.actualStart, b.actualStart, threshold: 0) }
        if a.actualFinish != nil { date(.actualFinish, a.actualFinish, b.actualFinish, threshold: 0) }
        if a.totalFloatHours != nil || b.totalFloatHours != nil, b.status != .completed {
            duration(.totalFloat, a.totalFloatHours, b.totalFloatHours)
        }
        text(.primaryConstraint, a.primaryConstraint?.description, b.primaryConstraint?.description)
        text(.secondaryConstraint, a.secondaryConstraint?.description, b.secondaryConstraint?.description)

        for type in Set(a.codes.keys).union(b.codes.keys).sorted() {
            let before = a.codes[type].map(Self.codeText), after = b.codes[type].map(Self.codeText)
            if before != after {
                changes.append(FieldChange(field: .activityCode, old: before, new: after, detail: type))
            }
        }
        for title in Set(a.userFields.keys).union(b.userFields.keys).sorted() {
            let x = a.userFields[title], y = b.userFields[title]
            guard x != y else { continue }
            var days: Double?
            if case .date(let from)? = x, case .date(let to)? = y { days = to.days(since: from) }
            changes.append(FieldChange(field: .userField, old: x?.description, new: y?.description, days: days,
                                       detail: title))
        }

        // Notebook entries by topic, expenses by item, steps by name.
        func grouped<T>(_ list: [T], _ key: (T) -> String) -> [String: [T]] { Dictionary(grouping: list, by: key) }
        let notesBefore = grouped(a.notes, \.topic).mapValues { $0.map(\.text).joined(separator: "\n\n") }
        let notesAfter = grouped(b.notes, \.topic).mapValues { $0.map(\.text).joined(separator: "\n\n") }
        for topic in Set(notesBefore.keys).union(notesAfter.keys).sorted() where notesBefore[topic] != notesAfter[topic] {
            changes.append(FieldChange(field: .note, old: notesBefore[topic], new: notesAfter[topic], detail: topic))
        }
        func cost(_ list: [Expense]?) -> (budget: Double, atCompletion: Double)? {
            list.map { ($0.reduce(0) { $0 + $1.budgetedCost }, $0.reduce(0) { $0 + $1.costAtCompletion }) }
        }
        let expensesBefore = grouped(a.expenses, \.name), expensesAfter = grouped(b.expenses, \.name)
        for name in Set(expensesBefore.keys).union(expensesAfter.keys).sorted() {
            let x = cost(expensesBefore[name]), y = cost(expensesAfter[name])
            func cents(_ v: Double?) -> Int? { v.map { Int(($0 * 100).rounded()) } }
            guard cents(x?.budget) != cents(y?.budget) || cents(x?.atCompletion) != cents(y?.atCompletion) else { continue }
            func describe(_ c: (budget: Double, atCompletion: Double)?) -> String? {
                c.map { "budget \(Format.number($0.budget)), at completion \(Format.number($0.atCompletion))" }
            }
            changes.append(FieldChange(field: .expense, old: describe(x), new: describe(y), detail: name,
                                       units: (y?.atCompletion ?? 0) - (x?.atCompletion ?? 0)))
        }
        func progress(_ step: Step?) -> String? {
            step.map { s in
                (s.isComplete ? "complete" : "\(Format.number(s.percentComplete ?? 0))%")
                    + (s.weight.map { ", weight \(Format.number($0))" } ?? "")
            }
        }
        let stepsBefore = grouped(a.steps, \.name).mapValues(\.first), stepsAfter = grouped(b.steps, \.name).mapValues(\.first)
        for name in Set(stepsBefore.keys).union(stepsAfter.keys).sorted() {
            let x = progress(stepsBefore[name] ?? nil), y = progress(stepsAfter[name] ?? nil)
            if x != y { changes.append(FieldChange(field: .step, old: x, new: y, detail: name)) }
        }

        // Assignments, by Resource ID (or Role ID): units, role, curve, and a finish that moved apart from the
        // activity's, counted on the resource's own calendar.
        let before = Self.assignments(a), after = Self.assignments(b)
        let activityMove = move(a.finish, b.finish) ?? 0
        for key in Set(before.keys).union(after.keys).sorted() {
            let x = before[key], y = after[key]
            if Format.roundedDays(x?.units) != Format.roundedDays(y?.units) {
                changes.append(FieldChange(field: .resource, old: x.map { Format.number($0.units) },
                                           new: y.map { Format.number($0.units) }, detail: key,
                                           units: (y?.units ?? 0) - (x?.units ?? 0)))
            }
            guard let x, let y else { continue }
            if x.isResource, x.roles != y.roles {
                changes.append(FieldChange(field: .resourceRole, old: x.roles, new: y.roles, detail: key))
            }
            if x.curves != y.curves {
                changes.append(FieldChange(field: .resourceCurve, old: x.curves, new: y.curves, detail: key))
            }
            if let from = x.finish, let to = y.finish, abs(to.days(since: from) - activityMove) >= 1.0 / 24 {
                let calendar = y.resourceID.flatMap { new.resources[$0]?.calendarID } ?? b.calendarID
                changes.append(FieldChange(field: .resourceFinish, old: from.description, new: to.description,
                                           days: to.days(since: from),
                                           workingDays: new.workingDays(from: from, to: to, calendar: calendar),
                                           detail: key))
            }
        }
        return changes
    }
}

extension ProgrammeDiff {
    static func codeText(_ value: ActivityCodeValue) -> String {
        value.description.isEmpty || value.description == value.value ? value.value : "\(value.value) (\(value.description))"
    }

    /// An activity's assignments of one resource (or role), taken together.
    struct AssignmentGroup {
        var resourceID: String?
        var units: Double = 0
        var roleCodes: Set<String> = []
        var curveNames: Set<String> = []
        var finish: XerDate?
        var isResource: Bool { resourceID != nil }
        var roles: String? { roleCodes.isEmpty ? nil : roleCodes.sorted().joined(separator: ", ") }
        /// None for P6's default curve, which spreads units evenly.
        var curves: String? { curveNames.isEmpty ? nil : curveNames.sorted().joined(separator: ", ") }
    }

    static func assignments(_ activity: Activity) -> [String: AssignmentGroup] {
        var groups: [String: AssignmentGroup] = [:]
        for assignment in activity.assignments {
            var group = groups[assignment.key] ?? AssignmentGroup(resourceID: assignment.resourceID)
            group.units += assignment.unitsAtCompletion
            if let role = assignment.roleCode { group.roleCodes.insert(role) }
            if let curve = assignment.curveName { group.curveNames.insert(curve) }
            if let finish = assignment.finish { group.finish = max(group.finish ?? finish, finish) }
            groups[assignment.key] = group
        }
        return groups
    }

    static func resources(_ old: Project, _ new: Project) -> [ResourceChange] {
        func totals(_ project: Project) -> [String: (units: Double, cost: Double)] {
            var totals: [String: (units: Double, cost: Double)] = [:]
            for activity in project.activities {
                for assignment in activity.assignments {
                    totals[assignment.key, default: (0, 0)].units += assignment.unitsAtCompletion
                    totals[assignment.key, default: (0, 0)].cost += assignment.costAtCompletion
                }
            }
            return totals
        }
        let before = totals(old), after = totals(new)
        let resourceNames = (Array(old.resources.values) + Array(new.resources.values)).map { ($0.code, $0.name) }
        let roleNames = (Array(old.roles.values) + Array(new.roles.values)).map { ("role \($0.code)", $0.name) }
        let names = Dictionary(resourceNames + roleNames, uniquingKeysWith: { _, last in last })
        return Set(before.keys).union(after.keys).sorted().compactMap { code -> ResourceChange? in
            let x = before[code], y = after[code]
            guard Format.roundedDays(x?.units) != Format.roundedDays(y?.units)
                    || Format.roundedDays(x?.cost) != Format.roundedDays(y?.cost) else { return nil }
            return ResourceChange(code: code, name: names[code] ?? "", oldUnits: x?.units, newUnits: y?.units,
                                  oldCost: x?.cost, newCost: y?.cost)
        }
    }
}

// MARK: - Logic

extension ProgrammeDiff {
    struct Ends: Hashable {
        let predecessor: String
        let successor: String
    }

    static func logic(_ old: Project, _ new: Project, critical: Set<String> = [])
        -> ([RelationshipSummary], [RelationshipSummary], [RelationshipChange]) {
        let before = Dictionary(grouping: old.relationships) { Ends(predecessor: $0.predecessorCode, successor: $0.successorCode) }
        let after = Dictionary(grouping: new.relationships) { Ends(predecessor: $0.predecessorCode, successor: $0.successorCode) }
        var added: [RelationshipSummary] = []
        var removed: [RelationshipSummary] = []
        var changed: [RelationshipChange] = []

        for (ends, was) in before {
            var was = was
            var now = after[ends] ?? []
            // The same type at both ends is the same link, perhaps with a new lag.
            for relationship in was {
                guard let i = now.firstIndex(where: { $0.type == relationship.type }) else { continue }
                let match = now.remove(at: i)
                if let j = was.firstIndex(of: relationship) { was.remove(at: j) }
                let x = relationship.lagHours / old.hoursPerDay(forLagOf: relationship)
                let y = match.lagHours / new.hoursPerDay(forLagOf: match)
                if Format.roundedDays(x) != Format.roundedDays(y) {
                    changed.append(RelationshipChange(match, in: new, old: RelationshipSummary(relationship, in: old, critical: critical), critical: critical))
                }
            }
            // One link either side that differs only in type: one link changed, not one gone and another made.
            if was.count == 1, now.count == 1 {
                changed.append(RelationshipChange(now[0], in: new, old: RelationshipSummary(was[0], in: old, critical: critical), critical: critical))
                continue
            }
            removed += was.map { RelationshipSummary($0, in: old, critical: critical) }
            added += now.map { RelationshipSummary($0, in: new, critical: critical) }
        }
        for (ends, now) in after where before[ends] == nil {
            added += now.map { RelationshipSummary($0, in: new, critical: critical) }
        }
        let order: (RelationshipSummary, RelationshipSummary) -> Bool = { a, b in
            let first = a.successor.localizedStandardCompare(b.successor)
            if first != .orderedSame { return first == .orderedAscending }
            return a.predecessor.localizedStandardCompare(b.predecessor) == .orderedAscending
        }
        return (added.sorted(by: order), removed.sorted(by: order),
                changed.sorted { order($0.new, $1.new) })
    }
}

// MARK: - Checks

extension ProgrammeDiff {
    static func checks(_ old: Project, _ new: Project, matched: [(old: Activity, new: Activity)],
                       removed: [ActivitySummary], changed: [ActivityChange],
                       relationshipsAdded: [RelationshipSummary], relationshipsRemoved: [RelationshipSummary],
                       relationshipsChanged: [RelationshipChange], calendarsChanged: [CalendarChange]) -> [Check] {
        var checks: [Check] = []
        func add(_ kind: Check.Kind, _ message: String, _ activities: [String]) {
            checks.append(Check(kind: kind, message: message, activities: activities))
        }
        func codes(_ field: ActivityField...) -> [String] {
            changed.filter { $0.changes.contains { field.contains($0.field) } }.map(\.code)
        }

        if let from = old.dataDate, let to = new.dataDate, to <= from {
            add(.dataDateNotAdvanced, to == from ? "The data date didn't move: \(to.dayText)."
                : "The data date went back, from \(from.dayText) to \(to.dayText).", [])
        }
        let rewritten = codes(.actualStart, .actualFinish)
        if !rewritten.isEmpty {
            add(.actualsChanged, "\(Format.count(rewritten.count, "activity", "activities")) had an actual date "
                + "changed or taken away after it had been reported.", rewritten)
        }
        let progressedRemoved = removed.filter { $0.status != ActivityStatus.notStarted.label }.map(\.code)
        if !progressedRemoved.isEmpty {
            add(.progressedActivitiesRemoved, "\(Format.count(progressedRemoved.count, "activity", "activities")) "
                + "that had started or finished were deleted.", progressedRemoved)
        }
        let durations = codes(.originalDuration)
        if !durations.isEmpty {
            add(.originalDurationsChanged, "\(Format.count(durations.count, "activity", "activities")) had their "
                + "original duration changed.", durations)
        }
        let constraints = codes(.primaryConstraint, .secondaryConstraint)
        if !constraints.isEmpty {
            add(.constraintsChanged, "\(Format.count(constraints.count, "activity", "activities")) had a constraint "
                + "added, changed or removed.", constraints)
        }
        // Logic changed where both ends were already complete changes nothing going forward, only the story.
        let complete = Set(old.activities.filter { $0.status == .completed }.map(\.code))
        let touched = (relationshipsAdded + relationshipsRemoved + relationshipsChanged.map(\.new))
            .filter { complete.contains($0.predecessor) && complete.contains($0.successor) }
        if !touched.isEmpty {
            add(.logicChangedOnCompletedWork, "\(Format.count(touched.count, "relationship", "relationships")) "
                + "between activities already complete were added, removed or changed.",
                Array(Set(touched.map(\.successor))).sorted())
        }
        if !calendarsChanged.isEmpty {
            add(.calendarsChanged, "\(Format.count(calendarsChanged.count, "calendar", "calendars")) changed: "
                + calendarsChanged.map(\.name).joined(separator: ", ") + ".", [])
        }
        if let dataDate = new.dataDate {
            let future = new.activities.filter {
                ($0.actualStart.map { $0 > dataDate } ?? false) || ($0.actualFinish.map { $0 > dataDate } ?? false)
            }.map(\.code)
            if !future.isEmpty {
                add(.actualsAfterDataDate, "\(Format.count(future.count, "activity", "activities")) in the new "
                    + "programme have actual dates after its data date.", future)
            }
        }
        return checks
    }
}

// MARK: - What the diff is made of

public struct ProjectSummary: Sendable, Codable {
    public let code: String
    public let name: String?
    public let dataDate: XerDate?
    public let finish: XerDate?
    public let activities: Int
    public let relationships: Int
    public let critical: Int
    public let criticalPath: String

    public init(_ project: Project) {
        code = project.code
        name = project.name
        dataDate = project.dataDate
        finish = project.scheduledFinish
        activities = project.activities.count
        relationships = project.relationships.count
        critical = project.criticalActivities.count
        criticalPath = project.criticalPath.description
    }
}

public struct ActivitySummary: Sendable, Codable, Hashable {
    public let code: String
    public let name: String
    public let type: String
    public let status: String
    public let wbs: String?
    public let start: XerDate?
    public let finish: XerDate?
    public let originalDurationDays: Double?
    public let totalFloatDays: Double?
    public let critical: Bool

    public init(_ activity: Activity, in project: Project) {
        let day = project.hoursPerDay(for: activity)
        code = activity.code
        name = activity.name
        type = activity.type.label
        status = activity.status.label
        wbs = project.wbsPath(activity.wbsID)
        start = activity.start
        finish = activity.finish
        originalDurationDays = activity.originalDurationHours.map { $0 / day }
        totalFloatDays = activity.status == .completed ? nil : activity.totalFloatHours.map { $0 / day }
        critical = project.isCritical(activity)
    }
}

public struct ActivityChange: Sendable, Codable, Hashable {
    public let code: String
    public let name: String
    /// Critical in the new programme.
    public let critical: Bool
    public let finishMoveDays: Double?
    public let finishMoveWorkingDays: Double?
    /// How far its finish moved beyond what its predecessors pushed it (calendar days): the part of the move that
    /// started here. Near zero for an activity that only followed its predecessors.
    public let ownMoveDays: Double?
    public let changes: [FieldChange]
}

public enum ActivityField: String, Sendable, Codable, Hashable {
    case name, wbs, type, calendar, status, originalDuration, remainingDuration, start, finish
    case actualStart, actualFinish, totalFloat, primaryConstraint, secondaryConstraint
    /// An activity code's value; the change's detail names the code.
    case activityCode
    /// A resource's units at completion on the activity; the change's detail gives its Resource ID (or "role" and
    /// the Role ID, for an assignment of a role alone).
    case resource
    /// The role a resource is assigned in.
    case resourceRole
    /// The curve a resource's units follow (none for P6's default, spread evenly).
    case resourceCurve
    /// A resource's finish on the activity, where it moved apart from the activity's own finish.
    case resourceFinish
    /// A user-defined field; the change's detail gives its title.
    case userField
    /// A notebook entry's text; the change's detail gives its topic.
    case note
    /// An expense's cost; the change's detail gives the expense item.
    case expense
    /// A step's progress or weight; the change's detail gives the step.
    case step

    public var label: String {
        switch self {
        case .name: "Name"
        case .wbs: "WBS"
        case .type: "Type"
        case .calendar: "Calendar"
        case .status: "Status"
        case .originalDuration: "Original duration"
        case .remainingDuration: "Remaining duration"
        case .start: "Start"
        case .finish: "Finish"
        case .actualStart: "Actual start"
        case .actualFinish: "Actual finish"
        case .totalFloat: "Total float"
        case .primaryConstraint: "Constraint"
        case .secondaryConstraint: "Secondary constraint"
        case .activityCode: "Activity code"
        case .resource: "Resource units"
        case .resourceRole: "Resource role"
        case .resourceCurve: "Resource curve"
        case .resourceFinish: "Resource finish"
        case .userField: "User field"
        case .note: "Note"
        case .expense: "Expense"
        case .step: "Step"
        }
    }

    public var isDate: Bool { [.start, .finish, .actualStart, .actualFinish, .resourceFinish].contains(self) }
}

public struct FieldChange: Sendable, Codable, Hashable {
    public let field: ActivityField
    public let old: String?
    public let new: String?
    /// How far it moved, in days: calendar days for dates, working days for durations and float.
    public let days: Double?
    /// For a date, how far it moved in working days on the activity's calendar (the resource's, for a resource).
    public let workingDays: Double?
    /// Which activity code or resource the change is to.
    public let detail: String?
    /// For a resource, the change in its units.
    public let units: Double?

    public init(field: ActivityField, old: String?, new: String?, days: Double? = nil, workingDays: Double? = nil,
                detail: String? = nil, units: Double? = nil) {
        self.field = field
        self.old = old
        self.new = new
        self.days = days
        self.workingDays = workingDays
        self.detail = detail
        self.units = units
    }
}

/// A resource's units and cost at completion (actual plus remaining) across a project.
public struct ResourceChange: Sendable, Codable, Hashable {
    public let code: String
    public let name: String
    public let oldUnits: Double?
    public let newUnits: Double?
    public let oldCost: Double?
    public let newCost: Double?
}

/// An activity on the new programme's longest path, and how it got there.
public struct LongestPathEntry: Sendable, Codable, Hashable {
    public let activity: ActivitySummary
    /// It was on the old programme's longest path too.
    public let wasOnPath: Bool
    /// It's new in this programme.
    public let added: Bool
    public let finishMoveDays: Double?
    /// The part of its finish's move that started here (see `ActivityChange.ownMoveDays`).
    public let ownMoveDays: Double?
    public let changes: [FieldChange]
}

public struct CriticalChange: Sendable, Codable, Hashable {
    public enum Reason: String, Sendable, Codable, Hashable { case added, removed, completed }
    public let activity: ActivitySummary
    /// Why it joined or left, when it's not simply its float.
    public let reason: Reason?

    init(_ activity: ActivitySummary, reason: Reason?) {
        self.activity = activity
        self.reason = reason
    }
}

public struct RelationshipSummary: Sendable, Codable, Hashable {
    public let predecessor: String
    public let successor: String
    public let type: String
    public let lagDays: Double
    public let external: Bool
    /// One of its ends is critical in the old programme or the new.
    public let touchesCriticalPath: Bool

    public init(_ relationship: Relationship, in project: Project, critical: Set<String> = []) {
        predecessor = relationship.predecessorCode
        successor = relationship.successorCode
        touchesCriticalPath = critical.contains(relationship.predecessorCode) || critical.contains(relationship.successorCode)
        type = relationship.type.label
        lagDays = relationship.lagHours / project.hoursPerDay(forLagOf: relationship)
        external = relationship.isExternal
    }
}

public struct RelationshipChange: Sendable, Codable, Hashable {
    public let old: RelationshipSummary
    public let new: RelationshipSummary

    init(_ relationship: Relationship, in project: Project, old: RelationshipSummary, critical: Set<String> = []) {
        self.old = old
        new = RelationshipSummary(relationship, in: project, critical: critical)
    }
}

public struct CalendarChange: Sendable, Codable, Hashable {
    public let name: String
    public let changes: [String]
}

/// Something in the new programme worth a closer look, of the kind delay experts check update to update.
public struct Check: Sendable, Codable, Hashable {
    public enum Kind: String, Sendable, Codable, Hashable {
        case dataDateNotAdvanced, actualsChanged, progressedActivitiesRemoved, originalDurationsChanged
        case constraintsChanged, logicChangedOnCompletedWork, calendarsChanged, actualsAfterDataDate
    }
    public let kind: Kind
    public let message: String
    /// The Activity IDs it's about.
    public let activities: [String]
}

// MARK: - Issues, risks, documents and WBS notes

/// An issue, risk, document or WBS notebook entry, as listed in a comparison.
public struct RecordSummary: Sendable, Codable, Hashable {
    public let kind: ProjectRecord.Kind
    public let key: String
    public let name: String
    public let status: String?
    /// The Activity IDs it's attached to.
    public let activities: [String]
}

/// What changed in an issue, risk, document or WBS notebook entry.
public struct RecordChange: Sendable, Codable, Hashable {
    public let record: RecordSummary
    /// Each change, as "Status: Open → Closed".
    public let changes: [String]
}

extension ProgrammeDiff {
    static func records(_ old: Project, _ new: Project) -> ([RecordSummary], [RecordSummary], [RecordChange]) {
        func summary(_ r: ProjectRecord, in project: Project) -> RecordSummary {
            RecordSummary(kind: r.kind, key: r.key, name: r.name, status: r.status,
                          activities: r.activityIDs.map { project.activity(id: $0)?.code ?? "[\($0)]" }.sorted())
        }
        func keyed(_ project: Project) -> [String: ProjectRecord] {
            Dictionary(project.records.map { ("\($0.kind.rawValue) \($0.key)", $0) }, uniquingKeysWith: { first, _ in first })
        }
        let before = keyed(old), after = keyed(new)
        func order(_ a: RecordSummary, _ b: RecordSummary) -> Bool {
            a.kind != b.kind ? ProjectRecord.Kind.allCases.firstIndex(of: a.kind)! < ProjectRecord.Kind.allCases.firstIndex(of: b.kind)!
                : a.key.localizedStandardCompare(b.key) == .orderedAscending
        }
        let added = after.filter { before[$0.key] == nil }.map { summary($0.value, in: new) }.sorted(by: order)
        let removed = before.filter { after[$0.key] == nil }.map { summary($0.value, in: old) }.sorted(by: order)
        var changed: [RecordChange] = []
        for (key, x) in before {
            guard let y = after[key] else { continue }
            let a = summary(x, in: old), b = summary(y, in: new)
            var what: [String] = []
            func compare(_ label: String, _ p: String?, _ q: String?) {
                if p != q { what.append("\(label): \(p ?? "none") → \(q ?? "none")") }
            }
            compare("Name", x.name, y.name)
            compare("Status", x.status, y.status)
            if x.text != y.text { what.append(x.text == nil ? "Text added" : y.text == nil ? "Text removed" : "Text changed") }
            for field in Set(x.details.keys).union(y.details.keys).sorted() { compare(field, x.details[field], y.details[field]) }
            if a.activities != b.activities {
                compare("Activities", a.activities.joined(separator: ", "), b.activities.joined(separator: ", "))
            }
            if !what.isEmpty { changed.append(RecordChange(record: b, changes: what)) }
        }
        return (added, removed, changed.sorted { order($0.record, $1.record) })
    }
}
