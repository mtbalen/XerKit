import Foundation

// MARK: Time impact analysis

/// New activities and links that model a delay event, for inserting into a programme (`Project.timeImpact(of:)`).
/// Links name activities by Activity ID, the fragnet's own or the programme's.
public struct Fragnet: Sendable, Hashable {
    public struct Activity: Sendable, Hashable {
        public var code: String
        public var name: String
        public var durationHours: Double
        /// The calendar, by id; the project's default if nil.
        public var calendarID: String?
        /// When the event lets the work start, held as a start-on-or-after constraint.
        public var startOnOrAfter: XerDate?

        public init(code: String, name: String, durationHours: Double, calendarID: String? = nil,
                    startOnOrAfter: XerDate? = nil) {
            self.code = code
            self.name = name
            self.durationHours = durationHours
            self.calendarID = calendarID
            self.startOnOrAfter = startOnOrAfter
        }
    }

    public struct Link: Sendable, Hashable {
        public var predecessor: String
        public var successor: String
        public var type: RelationshipType
        public var lagHours: Double

        public init(predecessor: String, successor: String, type: RelationshipType = .finishToStart, lagHours: Double = 0) {
            self.predecessor = predecessor
            self.successor = successor
            self.type = type
            self.lagHours = lagHours
        }
    }

    public var name: String
    public var activities: [Activity]
    public var links: [Link]

    public init(name: String, activities: [Activity], links: [Link]) {
        self.name = name
        self.activities = activities
        self.links = links
    }
}

public enum DelayAnalysisError: Error, Equatable, CustomStringConvertible {
    /// A link names an Activity ID that is in neither the programme nor the fragnet.
    case unknownActivity(String)
    /// A fragnet activity's ID is already used in the programme or the fragnet.
    case activityIDInUse(String)
    /// Windows analysis needs two updates or more.
    case tooFewUpdates

    public var description: String {
        switch self {
        case .unknownActivity(let code): "No activity \(code) in the programme or the fragnet"
        case .activityIDInUse(let code): "Activity ID \(code) is already used"
        case .tooFewUpdates: "Windows analysis needs at least two updates"
        }
    }
}

/// An activity's dates and float, as rescheduled.
public struct AnalysedActivity: Sendable, Hashable, Codable {
    public let code: String
    public let name: String
    public let start: XerDate?
    public let finish: XerDate?
    public let totalFloatDays: Double?
    public let onLongestPath: Bool
}

/// An activity whose finish moved.
public struct ActivityMove: Sendable, Hashable, Codable {
    public let code: String
    public let name: String
    public let before: XerDate?
    public let after: XerDate?
    /// Working days on the activity's calendar: positive when later.
    public let workingDays: Double
}

/// What a delay event does to the programme: the programme rescheduled by XerKit without the fragnet and with it,
/// from the same data date and on the same options, so the two differ only by the fragnet.
public struct TimeImpact: Sendable {
    public let fragnet: String
    public let dataDate: XerDate?
    public let unimpactedFinish: XerDate?
    public let impactedFinish: XerDate?
    /// The delay to the finish in calendar days.
    public let delayDays: Double?
    /// The delay to the finish in working days on the project's default calendar.
    public let delayWorkingDays: Double?
    /// The fragnet's activities as scheduled in the impacted programme.
    public let fragnetActivities: [AnalysedActivity]
    /// The longest path in the impacted programme from the first fragnet activity on it to the finish; empty if
    /// the fragnet isn't on it.
    public let path: [AnalysedActivity]
    /// Open activities whose finish moved, the latest move first.
    public let moved: [ActivityMove]
    /// Links left out of the impacted programme because they close a loop.
    public let loopLinks: [Relationship]
    public let unimpacted: Project
    public let impacted: Project
    /// How closely XerKit reproduced P6's own dates for the programme as it was given, before the fragnet.
    public let check: ScheduleCheck
    /// Activities where XerKit's dates for the programme differ from P6's and that matter here: on the path to the
    /// finish (before or after the fragnet) or moved by it.
    public let relevantDifferences: [String]

    /// The result follows P6's rules exactly: XerKit reproduced the programme's own dates before the fragnet went in.
    public var isVerified: Bool { check.isExact }

    public func markdown() -> String {
        var lines = ["# Time impact: \(fragnet)", ""]
        lines.append("**Check against P6:** " + check.summary
            + (isVerified ? " The result below follows P6's own scheduling of this programme."
                : relevantDifferences.isEmpty
                    ? " None of them is on the path to the finish or moved by the fragnet."
                    : " \(relevantDifferences.count) of them are on the path to the finish or moved by the fragnet ("
                        + relevantDifferences.prefix(20).joined(separator: ", ") + (relevantDifferences.count > 20 ? ", …" : "")
                        + "), so the delay below may not be what P6 would give."))
        lines.append("")
        func day(_ d: XerDate?) -> String { d?.description ?? "–" }
        lines.append("| | Finish |")
        lines.append("|---|---|")
        lines.append("| Unimpacted | \(day(unimpactedFinish)) |")
        lines.append("| Impacted | \(day(impactedFinish)) |")
        lines.append("")
        lines.append("Data date \(day(dataDate)). Delay to the finish: "
            + (delayWorkingDays.map { Format.signedDays($0) + " working" } ?? "–")
            + (delayDays.map { ", \(Format.signedDays($0)) calendar" } ?? "") + ".")
        lines.append("")
        lines.append("## Fragnet")
        lines.append("")
        lines.append("| Activity | Name | Start | Finish | Total float | Longest path |")
        lines.append("|---|---|---|---|---|---|")
        for a in fragnetActivities {
            lines.append("| \(a.code) | \(ReportText.cell(a.name)) | \(day(a.start)) | \(day(a.finish)) | "
                + "\(a.totalFloatDays.map(Format.days) ?? "–") | \(a.onLongestPath ? "yes" : "") |")
        }
        lines.append("")
        if path.isEmpty {
            lines.append("The fragnet is not on the longest path.")
        } else {
            lines.append("## Path to the finish (\(path.count))")
            lines.append("")
            lines.append(path.map(\.code).joined(separator: " → "))
        }
        if !moved.isEmpty {
            lines.append("")
            lines.append("## Activities moved (\(moved.count))")
            lines.append("")
            lines.append("| Activity | Name | Finish before | Finish after | Move |")
            lines.append("|---|---|---|---|---|")
            for m in moved.prefix(50) {
                lines.append("| \(m.code) | \(ReportText.cell(m.name)) | \(day(m.before)) | \(day(m.after)) | \(Format.signedDays(m.workingDays)) |")
            }
            if moved.count > 50 { lines += ["", "… and \(moved.count - 50) more."] }
        }
        if !loopLinks.isEmpty {
            lines.append("")
            lines.append("\(loopLinks.count) link(s) left out because they close a loop: "
                + loopLinks.map { "\($0.predecessorCode) → \($0.successorCode)" }.joined(separator: ", ") + ".")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension Project {
    /// Inserts a fragnet and reschedules, against the programme rescheduled without it. Both are scheduled by
    /// XerKit, from the data date given or the project's own, so the difference is the fragnet's alone.
    public func timeImpact(of fragnet: Fragnet, options: SchedulingOptions? = nil,
                           dataDate: XerDate? = nil) throws -> TimeImpact {
        var ids: [String: String] = Dictionary(activities.map { ($0.code, $0.id) }, uniquingKeysWith: { first, _ in first })
        var added: [Activity] = []
        for f in fragnet.activities {
            guard ids[f.code] == nil else { throw DelayAnalysisError.activityIDInUse(f.code) }
            let id = "fragnet-\(f.code)"
            ids[f.code] = id
            added.append(Activity(id: id, code: f.code, name: f.name, calendarID: f.calendarID ?? defaultCalendarID,
                                  originalDurationHours: f.durationHours, remainingDurationHours: f.durationHours,
                                  primaryConstraint: f.startOnOrAfter.flatMap { Constraint(type: ConstraintType.startOnOrAfter.rawValue, date: $0) }))
        }
        var links = relationships
        for (i, link) in fragnet.links.enumerated() {
            guard let from = ids[link.predecessor] else { throw DelayAnalysisError.unknownActivity(link.predecessor) }
            guard let to = ids[link.successor] else { throw DelayAnalysisError.unknownActivity(link.successor) }
            links.append(Relationship(id: "fragnet-link-\(i + 1)", predecessorID: from, successorID: to,
                                      predecessorCode: link.predecessor, successorCode: link.successor,
                                      type: link.type, lagHours: link.lagHours))
        }
        var withFragnet = self
        withFragnet.replace(activities: activities + added, relationships: links)

        let before = rescheduled(options: options, dataDate: dataDate)
        let after = withFragnet.rescheduled(options: options, dataDate: dataDate)
        let unimpacted = before.project, impacted = after.project
        let fragnetIDs = Set(added.map(\.id))

        let path = impacted.longestPath.filter { $0.status != .completed }
        let firstOnPath = path.firstIndex { fragnetIDs.contains($0.id) }
        let moved = Self.moves(from: unimpacted, to: impacted)
        let finishDays = Self.days(unimpacted.scheduledFinish, impacted.scheduledFinish)
        let finishWorking = Self.working(unimpacted.scheduledFinish, impacted.scheduledFinish, in: impacted)
        let check = checkSchedule(options: options)
        let relevant = Set(path.map(\.code) + moved.map(\.code) + unimpacted.longestPath.map(\.code))
        let differences = check.different.filter(relevant.contains)
        return TimeImpact(
            fragnet: fragnet.name, dataDate: impacted.dataDate, unimpactedFinish: unimpacted.scheduledFinish,
            impactedFinish: impacted.scheduledFinish, delayDays: finishDays, delayWorkingDays: finishWorking,
            fragnetActivities: added.compactMap { impacted.activity(id: $0.id).map(impacted.analysed) },
            path: firstOnPath.map { path[$0...].map(impacted.analysed) } ?? [],
            moved: moved, loopLinks: after.loopLinks, unimpacted: unimpacted, impacted: impacted,
            check: check, relevantDifferences: differences)
    }

    func analysed(_ a: Activity) -> AnalysedActivity {
        AnalysedActivity(code: a.code, name: a.name, start: a.start, finish: a.finish,
                         totalFloatDays: a.totalFloatHours.map { $0 / hoursPerDay(for: a) }, onLongestPath: a.onLongestPath)
    }

    /// Open activities in both whose finish differs by more than a minute, by Activity ID, latest move first.
    static func moves(from old: Project, to new: Project) -> [ActivityMove] {
        new.activities.compactMap { a -> ActivityMove? in
            guard a.status != .completed, a.type != .levelOfEffort, a.type != .wbsSummary,
                  let was = old.activity(code: a.code), let before = was.finish, let after = a.finish,
                  abs(after.minutes - before.minutes) > 1,
                  let working = new.workingDays(from: before, to: after, for: a) else { return nil }
            return ActivityMove(code: a.code, name: a.name, before: before, after: after, workingDays: working)
        }.sorted { ($0.workingDays, $1.code) > ($1.workingDays, $0.code) }
    }

    static func days(_ from: XerDate?, _ to: XerDate?) -> Double? {
        guard let from, let to else { return nil }
        return to.days(since: from)
    }

    static func working(_ from: XerDate?, _ to: XerDate?, in project: Project) -> Double? {
        guard let from, let to else { return nil }
        return project.workingDays(from: from, to: to)
    }
}

// MARK: Windows analysis

/// The finish followed from update to update. Each window runs from one update's data date to the next; its move
/// in the finish can be split, by a half-step, into what progress did and what revisions did; and the activities on
/// the longest path at the window's start show where the time went.
public struct WindowsAnalysis: Sendable {
    public struct Update: Sendable, Hashable, Codable {
        public let code: String
        public let dataDate: XerDate?
        /// The finish as P6 scheduled it.
        public let finish: XerDate?
    }

    /// An activity on the longest path at the start of a window, with where its finish went by the end.
    public struct Driver: Sendable, Hashable, Codable {
        public let code: String
        public let name: String
        /// Its finish at the start of the window.
        public let plannedFinish: XerDate?
        /// Its actual finish or forecast at the end of the window; nil if it was taken out.
        public let finish: XerDate?
        /// Working days later on its calendar.
        public let slipWorkingDays: Double?
        public let stillOnLongestPath: Bool
        public let completed: Bool
    }

    public struct Window: Sendable {
        public let from: Update
        public let to: Update
        public let dataDateMoveDays: Double?
        public let finishMoveDays: Double?
        public let finishMoveWorkingDays: Double?
        /// The half-step: the earlier update's logic and durations with the later one's progress and data date,
        /// rescheduled by XerKit. Nil when not asked for.
        public let halfStep: HalfStep?
        /// The longest path at the window's start, for the work that fell in the window (starting before its end).
        public let drivers: [Driver]
    }

    /// A window's move split between progress and revisions, in working days on the later update's default
    /// calendar. All three finishes are XerKit's own, so the parts add up to the whole.
    public struct HalfStep: Sendable, Hashable, Codable {
        public let startFinish: XerDate?
        public let halfStepFinish: XerDate?
        public let endFinish: XerDate?
        public let progressWorkingDays: Double?
        public let revisionsWorkingDays: Double?
        /// Whether XerKit reproduced P6's dates exactly for the update at each end of the window. Only when both
        /// did does the split follow P6's own scheduling.
        public let startReproducesP6: Bool
        public let endReproducesP6: Bool
        public var isVerified: Bool { startReproducesP6 && endReproducesP6 }
    }

    public let windows: [Window]

    /// The finish's move over every window, in calendar and working days.
    public var totalFinishMoveDays: Double? { Project.days(windows.first?.from.finish, windows.last?.to.finish) }
    public let totalFinishMoveWorkingDays: Double?

    /// Updates are sorted by data date; each is compared with the one before it.
    public init(updates: [Project], halfSteps: Bool = true) throws {
        let ordered = updates.sorted { ($0.dataDate?.minutes ?? .min) < ($1.dataDate?.minutes ?? .min) }
        guard ordered.count >= 2 else { throw DelayAnalysisError.tooFewUpdates }
        var own: [Int: (finish: XerDate?, exact: Bool)] = [:]
        func ownFinish(_ i: Int) -> (finish: XerDate?, exact: Bool) {
            if let f = own[i] { return f }
            let check = ordered[i].checkSchedule()
            let f = (check.finishXerKit, check.isExact)
            own[i] = f
            return f
        }
        func update(_ p: Project) -> Update { Update(code: p.code, dataDate: p.dataDate, finish: p.scheduledFinish) }
        windows = (1..<ordered.count).map { i in
            let old = ordered[i - 1], new = ordered[i]
            var half: HalfStep?
            if halfSteps {
                let start = ownFinish(i - 1), end = ownFinish(i)
                let middle = Self.halfStep(from: old, to: new).rescheduled().finish
                half = HalfStep(startFinish: start.finish, halfStepFinish: middle, endFinish: end.finish,
                                progressWorkingDays: Project.working(start.finish, middle, in: new),
                                revisionsWorkingDays: Project.working(middle, end.finish, in: new),
                                startReproducesP6: start.exact, endReproducesP6: end.exact)
            }
            return Window(from: update(old), to: update(new), dataDateMoveDays: Project.days(old.dataDate, new.dataDate),
                          finishMoveDays: Project.days(old.scheduledFinish, new.scheduledFinish),
                          finishMoveWorkingDays: Project.working(old.scheduledFinish, new.scheduledFinish, in: new),
                          halfStep: half, drivers: Self.drivers(from: old, to: new))
        }
        totalFinishMoveWorkingDays = Project.working(ordered.first?.scheduledFinish, ordered.last?.scheduledFinish,
                                                     in: ordered.last!)
    }

    /// The earlier update with the later one's progress: activities started or finished by the later data date take
    /// its status, actual dates and remaining work; the rest, and all logic, durations and calendars, stay as they
    /// were. Activities added in the later update are left out, and those it removed are kept.
    public static func halfStep(from old: Project, to new: Project) -> Project {
        var project = old
        project.replace(activities: old.activities.map { a in
            guard let now = new.activity(code: a.code), now.status != .notStarted else { return a }
            var a = a
            a.status = now.status
            a.actualStart = now.actualStart
            a.actualFinish = now.actualFinish
            a.remainingDurationHours = now.remainingDurationHours
            a.remainingStart = now.remainingStart
            a.remainingFinish = now.remainingFinish
            a.expectedFinish = now.expectedFinish
            a.suspendDate = now.suspendDate
            a.resumeDate = now.resumeDate
            a.physicalPercentComplete = now.physicalPercentComplete
            return a
        })
        project.dataDate = new.dataDate
        return project
    }

    static func drivers(from old: Project, to new: Project) -> [Driver] {
        let end = new.dataDate
        let newPath = Set(new.longestPath.map(\.code))
        return old.longestPath.compactMap { a -> Driver? in
            guard a.status != .completed, a.type != .levelOfEffort, a.type != .wbsSummary else { return nil }
            if let end, let start = a.start, start >= end { return nil }
            let now = new.activity(code: a.code)
            let slip = a.finish.flatMap { before in now?.finish.flatMap { new.workingDays(from: before, to: $0, for: now!) } }
            return Driver(code: a.code, name: a.name, plannedFinish: a.finish, finish: now?.finish, slipWorkingDays: slip,
                          stillOnLongestPath: newPath.contains(a.code), completed: now?.status == .completed)
        }
    }

    public func markdown() -> String {
        func day(_ d: XerDate?) -> String { d?.dayText ?? "–" }
        func signed(_ d: Double?) -> String { d.map(Format.signedDays) ?? "–" }
        var lines = ["# Windows analysis", ""]
        let hasHalf = windows.contains { $0.halfStep != nil }
        lines.append("| Window | Data dates | Finish | Move | Working | " + (hasHalf ? "Progress | Revisions | Checked |" : ""))
        lines.append("|---|---|---|---|---|" + (hasHalf ? "---|---|---|" : ""))
        for (i, w) in windows.enumerated() {
            var row = "| \(i + 1): \(w.from.code) → \(w.to.code) | \(day(w.from.dataDate)) → \(day(w.to.dataDate)) | "
                + "\(day(w.from.finish)) → \(day(w.to.finish)) | \(signed(w.finishMoveDays)) | \(signed(w.finishMoveWorkingDays)) |"
            if hasHalf {
                row += " \(signed(w.halfStep?.progressWorkingDays)) | \(signed(w.halfStep?.revisionsWorkingDays)) | "
                    + (w.halfStep?.isVerified == true ? "yes" : "**no**") + " |"
            }
            lines.append(row)
        }
        lines.append("")
        lines.append("Over all windows the finish moved \(signed(totalFinishMoveDays)) (\(signed(totalFinishMoveWorkingDays)) working).")
        if hasHalf {
            lines.append("")
            lines.append("Progress and revisions come from a half-step: the earlier update with the later one's progress, "
                + "rescheduled by XerKit. \"Checked\" means XerKit reproduced P6's own dates exactly for both updates, so the "
                + "split follows P6's scheduling; where it says no, XerKit's dates differ from P6's somewhere in an update and "
                + "the split may not be what P6 would give.")
        }
        for (i, w) in windows.enumerated() where !w.drivers.isEmpty {
            lines.append("")
            lines.append("## Window \(i + 1): longest path at \(w.from.code) (\(w.drivers.count))")
            lines.append("")
            lines.append("| Activity | Name | Finish then | Finish now | Slip | Still on path |")
            lines.append("|---|---|---|---|---|---|")
            for d in w.drivers {
                let now = d.finish.map { day($0) + (d.completed ? " (done)" : "") } ?? "removed"
                lines.append("| \(d.code) | \(ReportText.cell(d.name)) | \(day(d.plannedFinish)) | \(now) | "
                    + "\(signed(d.slipWorkingDays)) | \(d.stillOnLongestPath ? "yes" : "") |")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
