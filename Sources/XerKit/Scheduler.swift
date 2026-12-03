import Foundation

/// How P6 was set to schedule a project (its Schedule Options), as far as XerKit follows them.
public struct SchedulingOptions: Sendable, Hashable {
    /// The calendar a relationship's lag is counted on: the predecessor's, as in P6, unless the project says otherwise.
    public var lagCalendar: LagCalendar = .predecessor
    /// Retained logic, P6's default: the rest of an in-progress activity waits for its unfinished predecessors.
    public var retainedLogic = true
    /// Progress override: the rest of an in-progress activity goes ahead regardless of its predecessors. Neither
    /// this nor retained logic means P6's "actual dates", scheduled here as retained logic.
    public var progressOverride = false
    /// A start-to-start lag from a started predecessor counts from its early (remaining) start rather than its
    /// actual start.
    public var startToStartLagFromEarlyStart = false
    /// The rest of an in-progress activity is scheduled to finish on its expected finish date, if it has one.
    public var useExpectedFinish = true
    /// The dates P6 kept for links to projects not in the export are scheduled from.
    public var useExternalDates = true
    /// Activities without successors get no float: their late finish is their early finish.
    public var openEndsCritical = false
    /// How total float is worked out.
    public var floatType: FloatType = .finish

    public enum FloatType: String, Sendable, Hashable {
        /// Late finish less early finish: P6's default ("FT_FF").
        case finish = "FT_FF"
        /// Late start less early start ("FT_SS").
        case start = "FT_SS"
        /// The smaller of the two ("FT_Min").
        case smallest = "FT_Min"
    }

    public init() {}

    init(p6 row: XerRow) {
        lagCalendar = LagCalendar(p6: row.value("sched_calendar_on_relationship_lag"))
        retainedLogic = row.value("sched_retained_logic").map { $0 == "Y" } ?? true
        progressOverride = row.flag("sched_progress_override")
        startToStartLagFromEarlyStart = row.flag("sched_lag_early_start_flag")
        useExpectedFinish = row.value("sched_use_expect_end_flag").map { $0 == "Y" } ?? true
        useExternalDates = row.value("sched_outer_depend_type").map { $0 != "SD_None" } ?? true
        openEndsCritical = row.flag("sched_open_critical_flag")
        floatType = row.value("sched_float_type").flatMap(FloatType.init) ?? .finish
    }
}

extension WorkPattern {
    /// Every minute of every day: what's used where a calendar can't be read.
    static let allDay = WorkPattern(week: Array(repeating: [0..<1440], count: 7))
    /// The most days scanned looking for working time before a calendar is taken to have none.
    static let searchDays = 40 * 366

    /// The first working moment at or after `date`.
    func nextWorkingStart(_ date: XerDate) -> XerDate {
        var day = date.dayNumber, minute = date.minutes - day * 1440
        for _ in 0..<Self.searchDays {
            for period in periods(onDay: day) where period.upperBound > minute {
                return XerDate(minutes: day * 1440 + max(period.lowerBound, minute))
            }
            day += 1
            minute = 0
        }
        return date
    }

    /// The last moment at or before `date` that working time runs up to.
    func previousWorkingEnd(_ date: XerDate) -> XerDate {
        var day = date.dayNumber, minute = date.minutes - day * 1440
        for _ in 0..<Self.searchDays {
            for period in periods(onDay: day).reversed() where period.lowerBound < minute {
                return XerDate(minutes: day * 1440 + min(period.upperBound, minute))
            }
            day -= 1
            minute = 1440
        }
        return date
    }

    /// Whether `date` falls in working time or at the end of it: where work can finish.
    func canFinish(at date: XerDate) -> Bool {
        let minute = date.minutes - date.dayNumber * 1440
        if periods(onDay: date.dayNumber).contains(where: { $0.lowerBound < minute && minute <= $0.upperBound }) { return true }
        return minute == 0 && periods(onDay: date.dayNumber - 1).last?.upperBound == 1440
    }

    /// Whether work can start at `date`: it falls in working time.
    func canStart(at date: XerDate) -> Bool {
        let minute = date.minutes - date.dayNumber * 1440
        return periods(onDay: date.dayNumber).contains { $0.contains(minute) }
    }

    /// `date` moved on by a number of working minutes, ending as the last of them ends.
    func adding(_ minutes: Int, to date: XerDate) -> XerDate {
        guard minutes > 0 else { return minutes == 0 ? date : subtracting(-minutes, from: date) }
        var remaining = minutes, day = date.dayNumber, minute = date.minutes - day * 1440
        for _ in 0..<Self.searchDays {
            for period in periods(onDay: day) where period.upperBound > minute {
                let from = max(period.lowerBound, minute)
                if remaining <= period.upperBound - from { return XerDate(minutes: day * 1440 + from + remaining) }
                remaining -= period.upperBound - from
            }
            day += 1
            minute = 0
        }
        return XerDate(minutes: date.minutes + minutes)
    }

    /// `date` moved back by a number of working minutes, ending as the first of them starts.
    func subtracting(_ minutes: Int, from date: XerDate) -> XerDate {
        guard minutes > 0 else { return minutes == 0 ? date : adding(-minutes, to: date) }
        var remaining = minutes, day = date.dayNumber, minute = date.minutes - day * 1440
        for _ in 0..<Self.searchDays {
            for period in periods(onDay: day).reversed() where period.lowerBound < minute {
                let to = min(period.upperBound, minute)
                if remaining <= to - period.lowerBound { return XerDate(minutes: day * 1440 + to - remaining) }
                remaining -= to - period.lowerBound
            }
            day -= 1
            minute = 1440
        }
        return XerDate(minutes: date.minutes - minutes)
    }
}

/// A project scheduled by XerKit rather than by P6.
public struct RescheduledProject: Sendable {
    /// The project with the dates, float and longest path XerKit worked out.
    public let project: Project
    /// Links left out because they close a loop in the logic, which can't be scheduled.
    public let loopLinks: [Relationship]
    /// The latest early finish of the open activities.
    public var finish: XerDate? { project.scheduledFinish }
}

extension Project {
    /// The project scheduled again from its data date (or another), with its own schedule options unless others are
    /// given: forward and backward passes on each activity's calendar, lags on the calendar the options name,
    /// constraints, expected finishes, external dates, level of effort and WBS summary activities, and the longest
    /// path traced through the links that drive.
    ///
    /// Not followed: resource levelling, resource calendars for resource-dependent activities (their own calendar is
    /// used), "as late as possible" (scheduled as soon as possible) and multiple float paths.
    public func rescheduled(options: SchedulingOptions? = nil, dataDate: XerDate? = nil) -> RescheduledProject {
        var scheduler = Scheduler(self, options: options ?? schedulingOptions, dataDate: dataDate ?? self.dataDate)
        return scheduler.run()
    }
}

struct Scheduler {
    let project: Project
    let options: SchedulingOptions
    let dataDate: XerDate
    let activities: [Activity]
    let links: [Relationship]
    var calendars: [WorkPattern] = []
    var duration: [Int] = []
    var into: [[Int]] = []
    var out: [[Int]] = []
    /// The links scheduling order follows: not those of level of effort and WBS summary activities, which are
    /// scheduled from the rest after it, so links both ways between them and the work they span aren't loops.
    var orderInto: [[Int]] = []
    var orderOut: [[Int]] = []
    var from: [Int] = []
    var to: [Int] = []
    var es: [XerDate?] = []
    var ef: [XerDate?] = []
    var ls: [XerDate?] = []
    var lf: [XerDate?] = []
    var driving: [[Int]] = []
    var loopLinks: [Relationship] = []
    var projectFinish: XerDate?

    init(_ project: Project, options: SchedulingOptions, dataDate: XerDate?) {
        self.project = project
        self.options = options
        activities = project.activities
        self.dataDate = dataDate ?? activities.compactMap(\.start).min() ?? XerDate(minutes: 0)
        let defaultPattern = project.defaultCalendarID.flatMap { project.calendars[$0]?.pattern } ?? .allDay
        calendars = activities.map { $0.calendarID.flatMap { project.calendars[$0]?.pattern } ?? defaultPattern }
        // Links to activities outside the project are scheduled from the external dates P6 kept instead.
        links = project.relationships.filter {
            project.indexByID[$0.predecessorID] != nil && project.indexByID[$0.successorID] != nil
        }
        from = links.map { project.indexByID[$0.predecessorID]! }
        to = links.map { project.indexByID[$0.successorID]! }
        into = Array(repeating: [], count: activities.count)
        out = into
        for k in links.indices {
            into[to[k]].append(k)
            out[from[k]].append(k)
        }
        orderInto = into.map { $0.filter { !isSummary(from[$0]) && !isSummary(to[$0]) } }
        orderOut = out.map { $0.filter { !isSummary(from[$0]) && !isSummary(to[$0]) } }
        duration = activities.indices.map(remainingMinutes)
    }

    func isSummary(_ i: Int) -> Bool { activities[i].type == .levelOfEffort || activities[i].type == .wbsSummary }

    /// The working minutes left to do: all of it until the activity starts.
    func remainingMinutes(_ i: Int) -> Int {
        let a = activities[i]
        if a.isMilestone { return 0 }
        let hours = a.status == .notStarted
            ? a.remainingDurationHours ?? a.originalDurationHours ?? 0
            : a.remainingDurationHours ?? 0
        return max(0, Int((hours * 60).rounded()))
    }

    func lagPattern(_ k: Int) -> WorkPattern {
        switch options.lagCalendar {
        case .successor: calendars[to[k]]
        case .predecessor: calendars[from[k]]
        case .projectDefault: project.defaultCalendarID.flatMap { project.calendars[$0]?.pattern } ?? .allDay
        case .twentyFourHour: .allDay
        }
    }

    func lagged(_ date: XerDate, _ k: Int, back: Bool = false) -> XerDate {
        let minutes = Int((links[k].lagHours * 60).rounded())
        guard minutes != 0 else { return date }
        return back ? lagPattern(k).subtracting(minutes, from: date) : lagPattern(k).adding(minutes, to: date)
    }

    /// The order to schedule in: every activity after its predecessors. Links that close a loop are dropped.
    mutating func order() -> [Int] {
        var count = orderInto.map { $0.count }
        var ready = activities.indices.filter { count[$0] == 0 }
        var order: [Int] = []
        var done = Array(repeating: false, count: activities.count)
        var dropped = Set<Int>()
        while order.count < activities.count {
            while let i = ready.popLast() {
                done[i] = true
                order.append(i)
                for k in orderOut[i] where !dropped.contains(k) {
                    count[to[k]] -= 1
                    if count[to[k]] == 0 { ready.append(to[k]) }
                }
            }
            guard order.count < activities.count else { break }
            // A loop: break it at the activity left with the fewest unscheduled predecessors.
            let stuck = activities.indices.filter { !done[$0] }.min { count[$0] < count[$1] }!
            for k in orderInto[stuck] where !done[from[k]] && !dropped.contains(k) {
                dropped.insert(k)
                loopLinks.append(links[k])
            }
            count[stuck] = 0
            ready.append(stuck)
        }
        into = into.map { $0.filter { !dropped.contains($0) } }
        out = out.map { $0.filter { !dropped.contains($0) } }
        return order
    }

    mutating func run() -> RescheduledProject {
        let n = activities.count
        es = Array(repeating: nil, count: n)
        ef = es
        ls = es
        lf = es
        driving = Array(repeating: [], count: n)
        let order = order()
        for i in order where !isSummary(i) { forward(i) }
        for i in order where activities[i].type == .levelOfEffort { levelOfEffort(i) }
        wbsSummaries()
        let open = activities.indices.filter { activities[$0].status != .completed && !isSummary($0) }
        let finish = open.compactMap { ef[$0] }.max()
        let lateFinish = project.mustFinishBy ?? finish
        projectFinish = finish
        for i in order.reversed() where !isSummary(i) { backward(i, projectFinish: lateFinish) }
        asLateAsPossible(order)
        return result(finish: finish)
    }

    // MARK: Forward

    mutating func forward(_ i: Int) {
        let a = activities[i]
        let calendar = calendars[i]
        let completed = a.status == .completed
        let started = a.status != .notStarted
        // Nothing starts before the project's planned start, even with the data date earlier.
        var startFrom = a.status == .notStarted ? max(dataDate, project.plannedStart ?? dataDate) : dataDate
        if a.status == .inProgress, let resume = a.resumeDate, a.suspendDate != nil { startFrom = max(startFrom, resume) }
        var finishFrom: XerDate?
        var candidates: [(link: Int, date: XerDate, finish: Bool)] = []

        if !started {
            if let c = a.primaryConstraint { apply(c, start: &startFrom, finish: &finishFrom) }
            if let c = a.secondaryConstraint { apply(c, start: &startFrom, finish: &finishFrom) }
            if options.useExternalDates, let date = a.externalEarlyStart { startFrom = max(startFrom, date) }
        } else if !completed {
            for c in [a.primaryConstraint, a.secondaryConstraint].compactMap({ $0 })
            where c.type == .finishOnOrAfter || c.type == .finishOn {
                if let date = c.date { finishFrom = max(finishFrom ?? date, date) }
            }
        }
        let followsLogic = !started || (options.retainedLogic && !options.progressOverride)
        if followsLogic {
            for k in into[i] where !isSummary(from[k]) {
                let p = from[k], predecessor = activities[p]
                // A lag from a started predecessor's start runs from its actual start, and its early dates being pushed
                // don't move it. Counted from its early start instead, what's left of the lag at the data date runs on
                // from its early start, pushed or not.
                var predecessorStart: XerDate? = predecessor.actualStart ?? es[p]
                if predecessor.status == .notStarted { predecessorStart = es[p] }
                var lagFromEarlyStart: XerDate?
                if options.startToStartLagFromEarlyStart, predecessor.status != .notStarted,
                   let actual = predecessor.actualStart, let early = es[p] {
                    let elapsed = max(0, lagPattern(k).workingMinutes(from: actual, to: dataDate))
                    let left = Int((links[k].lagHours * 60).rounded()) - elapsed
                    lagFromEarlyStart = left > 0 ? lagPattern(k).adding(left, to: early) : early
                }
                // From a completed predecessor the lag counts from its actual date, and what's left of it at the data
                // date runs on from the predecessor's early date, which unfinished work may have pushed past that.
                // Between two completed activities the lag is spent: only the predecessor's pushed dates carry over.
                // An actual date after the data date (progress recorded ahead of it) counts as at the data date.
                func date(_ early: XerDate?, actual: XerDate?) -> XerDate? {
                    guard predecessor.status == .completed, let actual = actual.map({ min($0, dataDate) }) else {
                        return early.map { lagged($0, k) }
                    }
                    if completed { return early ?? actual }
                    let lag = Int((links[k].lagHours * 60).rounded())
                    guard let early, lag > 0 else { return max(lagged(actual, k), early ?? actual) }
                    let left = lag - max(0, lagPattern(k).workingMinutes(from: actual, to: dataDate))
                    return max(lagged(actual, k), left > 0 ? lagPattern(k).adding(left, to: early) : early)
                }
                switch links[k].type {
                case .finishToStart:
                    if let d = date(ef[p], actual: predecessor.actualFinish) { candidates.append((k, d, false)) }
                case .startToStart:
                    if let d = lagFromEarlyStart ?? date(predecessor.status == .completed ? nil : predecessorStart,
                                                         actual: predecessor.actualStart) {
                        candidates.append((k, d, false))
                    }
                case .finishToFinish:
                    if let d = date(ef[p], actual: predecessor.actualFinish) { candidates.append((k, d, true)) }
                default:
                    if let d = lagFromEarlyStart ?? date(predecessor.status == .completed ? nil : predecessorStart,
                                                         actual: predecessor.actualStart) {
                        candidates.append((k, d, true))
                    }
                }
            }
        }
        for c in candidates {
            if c.finish { finishFrom = max(finishFrom ?? c.date, c.date) } else { startFrom = max(startFrom, c.date) }
        }

        var start: XerDate, finish: XerDate
        let minutes = duration(of: i, from: startFrom)
        if completed {
            // P6 keeps a completed activity's early dates at the data date, unless predecessors not yet finished
            // (under retained logic) push them later, and its successors follow them there.
            start = max(startFrom, finishFrom ?? startFrom)
            finish = start
        } else if a.type == .finishMilestone {
            let date = max(startFrom, finishFrom ?? startFrom)
            start = calendar.canFinish(at: date) ? date : calendar.nextWorkingStart(date)
            finish = start
        } else {
            start = calendar.nextWorkingStart(startFrom)
            finish = calendar.adding(minutes, to: start)
            if let finishFrom, finishFrom > finish {
                // Started work with nothing left to do waits for the next working time, as a start would.
                let asStart = started && minutes == 0 && a.type == .task
                finish = calendar.canFinish(at: finishFrom) && !asStart ? finishFrom : calendar.nextWorkingStart(finishFrom)
                start = a.type == .startMilestone ? finish : calendar.subtracting(minutes, from: finish)
                if a.type == .startMilestone { finish = start }
            }
        }
        for c in [a.primaryConstraint, a.secondaryConstraint].compactMap({ $0 }) {
            guard let date = c.date else { continue }
            if c.type == .mandatoryStart, !started {
                start = calendar.nextWorkingStart(date)
                finish = a.type == .finishMilestone ? start : calendar.adding(minutes, to: start)
            } else if c.type == .mandatoryFinish, !completed {
                finish = date
                if !started { start = a.isMilestone ? finish : calendar.subtracting(minutes, from: finish) }
            }
        }
        es[i] = start
        ef[i] = finish
        // The links that drive: each alone would put the activity where it is.
        for c in candidates {
            let lands = completed ? c.date == start : c.finish
                ? (calendar.canFinish(at: c.date) ? c.date : calendar.nextWorkingStart(c.date)) == finish
                : (a.type == .finishMilestone
                    ? (calendar.canFinish(at: c.date) ? c.date : calendar.nextWorkingStart(c.date)) == start
                    : calendar.nextWorkingStart(c.date) == start)
            if lands { driving[i].append(c.link) }
        }
    }

    /// The rest of the activity's work, in minutes: to its expected finish, if it's to be scheduled to one.
    func duration(of i: Int, from start: XerDate) -> Int {
        let a = activities[i]
        if options.useExpectedFinish, a.status == .inProgress, let expected = a.expectedFinish {
            return max(0, calendars[i].workingMinutes(from: calendars[i].nextWorkingStart(start), to: expected))
        }
        return duration[i]
    }

    func apply(_ constraint: Constraint, start: inout XerDate, finish: inout XerDate?) {
        guard let date = constraint.date else { return }
        switch constraint.type {
        case .startOnOrAfter, .startOn: start = max(start, date)
        case .finishOnOrAfter, .finishOn: finish = max(finish ?? date, date)
        default: break
        }
    }

    /// A level-of-effort activity runs from where its predecessors start it to where its successors need it to.
    mutating func levelOfEffort(_ i: Int) {
        let a = activities[i]
        if a.status == .completed { es[i] = a.actualStart; ef[i] = a.actualFinish; return }
        var start = a.status == .inProgress ? dataDate : dataDate
        for k in into[i] where !isSummary(from[k]) {
            let p = from[k]
            switch links[k].type {
            case .finishToStart: if let d = ef[p] { start = max(start, lagged(d, k)) }
            case .startToStart: if let d = activities[p].actualStart ?? es[p] { start = max(start, lagged(d, k)) }
            default: break
            }
        }
        start = calendars[i].nextWorkingStart(start)
        var finish: XerDate?
        for k in out[i] where !isSummary(to[k]) {
            let s = to[k], successor = activities[s]
            let date: XerDate?
            switch links[k].type {
            case .finishToStart, .startToStart: date = successor.status == .notStarted ? es[s] : successor.actualStart
            default: date = ef[s]
            }
            if let date { finish = max(finish ?? date, lagged(date, k, back: true)) }
        }
        es[i] = start
        ef[i] = max(finish ?? calendars[i].adding(duration[i], to: start), start)
        // On the longest path P6 counts it as driving the successors whose dates set its finish, and the predecessors
        // that start it as driving it.
        for k in into[i] where !isSummary(from[k]) {
            let p = from[k]
            let date: XerDate? = switch links[k].type {
            case .finishToStart: ef[p]
            case .startToStart: activities[p].actualStart ?? es[p]
            default: nil
            }
            if let date, calendars[i].nextWorkingStart(lagged(date, k)) == start { driving[i].append(k) }
        }
        for k in out[i] where !isSummary(to[k]) && activities[to[k]].status != .completed {
            if linkFloat(i, k) == 0 { driving[to[k]].append(k) }
        }
    }

    /// A WBS summary activity spans the activities in its WBS and below.
    mutating func wbsSummaries() {
        let summaries = activities.indices.filter { activities[$0].type == .wbsSummary }
        guard !summaries.isEmpty else { return }
        var children: [String: [String]] = [:]
        for node in project.wbs.values { if let parent = node.parentID { children[parent, default: []].append(node.id) } }
        var byWBS: [String: [Int]] = [:]
        for i in activities.indices where activities[i].type != .wbsSummary {
            if let wbs = activities[i].wbsID { byWBS[wbs, default: []].append(i) }
        }
        for i in summaries {
            guard let root = activities[i].wbsID else { continue }
            var stack = [root], seen: Set<String> = [root], members: [Int] = []
            while let node = stack.popLast() {
                members += byWBS[node] ?? []
                for child in children[node] ?? [] where seen.insert(child).inserted { stack.append(child) }
            }
            es[i] = members.compactMap { es[$0] }.min()
            ef[i] = members.compactMap { ef[$0] }.max()
        }
    }

    // MARK: Backward

    mutating func backward(_ i: Int, projectFinish: XerDate?) {
        let a = activities[i]
        let calendar = calendars[i]
        let completed = a.status == .completed
        let started = a.status != .notStarted
        var finishBy: XerDate?, startBy: XerDate?
        func limit(_ value: inout XerDate?, _ date: XerDate) { value = min(value ?? date, date) }
        var constrained = false
        for k in out[i] where !isSummary(to[k]) {
            let s = to[k], successor = activities[s]
            // Completed activities have late dates too, as P6 keeps them, and hold their predecessors to them.
            let successorStarted = successor.status != .notStarted
            guard !successorStarted || options.retainedLogic && !options.progressOverride else { continue }
            // From a started activity's start, or from a completed one, only what's left of the lag at the data date
            // counts, counted from its actual start (or finish, for a link from a completed activity's finish).
            func back(_ date: XerDate) -> XerDate {
                let fromStart = links[k].type == .startToStart || links[k].type == .startToFinish
                if completed, links[k].lagHours > 0, let actual = fromStart ? a.actualStart : a.actualFinish {
                    let left = Int((links[k].lagHours * 60).rounded())
                        - max(0, lagPattern(k).workingMinutes(from: min(actual, dataDate), to: dataDate))
                    return left > 0 ? lagPattern(k).subtracting(left, from: date) : date
                }
                if started, fromStart, let actual = a.actualStart {
                    let left = Int((links[k].lagHours * 60).rounded()) - max(0, lagPattern(k).workingMinutes(from: actual, to: dataDate))
                    return left > 0 ? lagPattern(k).subtracting(left, from: date) : date
                }
                return lagged(date, k, back: true)
            }
            switch links[k].type {
            case .finishToStart:
                guard let d = ls[s] else { continue }
                limit(&finishBy, back(d))
            case .startToStart:
                guard let d = ls[s] else { continue }
                limit(&startBy, back(d))
            case .finishToFinish:
                guard let d = lf[s] else { continue }
                limit(&finishBy, back(d))
            default:
                guard let d = lf[s] else { continue }
                limit(&startBy, back(d))
            }
            constrained = true
        }
        if !constrained {
            if options.openEndsCritical, let d = ef[i] { limit(&finishBy, d) }
            else if let projectFinish { limit(&finishBy, projectFinish) }
        }
        for c in [a.primaryConstraint, a.secondaryConstraint].compactMap({ $0 }) {
            guard let date = c.date else { continue }
            switch c.type {
            case .startOnOrBefore, .startOn: if !started { limit(&startBy, date) }
            case .finishOnOrBefore, .finishOn: if !completed { limit(&finishBy, date) }
            default: break
            }
        }
        if options.useExternalDates, let date = a.externalLateFinish { limit(&finishBy, date) }

        let minutes = duration(of: i, from: es[i] ?? dataDate)
        var start: XerDate, finish: XerDate
        // Held only by its start, an activity can finish its duration after its latest start.
        let latest = finishBy ?? startBy.map { calendar.adding(minutes, to: calendar.nextWorkingStart($0)) } ?? ef[i] ?? dataDate
        if completed {
            start = min(latest, startBy ?? latest)
            finish = start
        } else if a.isMilestone {
            var date = min(latest, startBy ?? latest)
            if a.type == .finishMilestone {
                if !calendar.canFinish(at: date) { date = calendar.previousWorkingEnd(date) }
            } else if !calendar.canStart(at: date) {
                date = calendar.previousWorkingEnd(date)
            }
            start = date
            finish = date
        } else {
            finish = calendar.previousWorkingEnd(latest)
            start = calendar.subtracting(minutes, from: finish)
            if let startBy, startBy < start {
                // Held at a time outside working hours that is no earlier in working time, the late start is that time.
                if calendar.nextWorkingStart(startBy) == start {
                    start = startBy
                } else {
                    start = calendar.nextWorkingStart(startBy)
                    if start > startBy, calendar.workingMinutes(from: startBy, to: start) > 0 { start = startBy }
                    finish = calendar.adding(minutes, to: start)
                }
            }
        }
        for c in [a.primaryConstraint, a.secondaryConstraint].compactMap({ $0 }) {
            guard let date = c.date else { continue }
            if c.type == .mandatoryStart, !started {
                start = calendar.nextWorkingStart(date)
                finish = a.isMilestone ? start : calendar.adding(minutes, to: start)
            } else if c.type == .mandatoryFinish, !completed {
                finish = date
                start = a.isMilestone ? finish : calendar.subtracting(minutes, from: finish)
            }
        }
        ls[i] = start
        lf[i] = finish
    }

    /// An activity to be done as late as possible is moved on by its free float: as late as it can go without
    /// moving a successor. Latest first, so each moves against its successors' final dates.
    mutating func asLateAsPossible(_ order: [Int]) {
        for i in order.reversed() where activities[i].status != .completed && !isSummary(i) {
            let a = activities[i]
            guard [a.primaryConstraint, a.secondaryConstraint].contains(where: { $0?.type == .asLateAsPossible }),
                  let start = es[i], let end = ef[i] else { continue }
            // Without successors it can go as late as its late finish.
            // Completed successors hold it too: their early dates are where the work before them pushed them.
            let float = freeFloat(i, completedToo: true) ?? lf[i].map { calendars[i].workingMinutes(from: end, to: $0) } ?? 0
            guard float > 0 else { continue }
            let calendar = calendars[i]
            if a.isMilestone {
                let date = calendar.adding(float, to: end)
                es[i] = date
                ef[i] = date
            } else {
                ef[i] = calendar.adding(float, to: end)
                es[i] = calendar.subtracting(calendar.workingMinutes(from: start, to: end), from: ef[i]!)
            }
            // Moved away from its predecessors, they no longer drive it; moved up against its successors, it now
            // drives those it has no float left to.
            driving[i] = driving[i].filter { linkFloat(from[$0], $0) == 0 }
            for k in out[i] where !isSummary(to[k]) && activities[to[k]].status != .completed {
                guard let mine = linkFloat(i, k), mine == 0, !driving[to[k]].contains(k) else { continue }
                driving[to[k]].append(k)
            }
        }
    }

    // MARK: Result

    func result(finish: XerDate?) -> RescheduledProject {
        // The longest path: back from the open activities finishing last, through the links that drive.
        var onPath = Set<Int>()
        if let finish {
            var queue = activities.indices.filter {
                activities[$0].status != .completed && !isSummary($0) && ef[$0].map { finish.minutes - $0.minutes <= 1 } ?? false
            }
            onPath = Set(queue)
            // Through completed activities too, whose pushed dates carry the path on to what holds them; only
            // open ones are on it.
            while let i = queue.popLast() {
                for k in driving[i] where onPath.insert(from[k]).inserted { queue.append(from[k]) }
            }
            onPath = onPath.filter { activities[$0].status != .completed }
        }
        var updated = activities
        for i in updated.indices {
            var a = updated[i]
            a.onLongestPath = onPath.contains(i)
            guard let start = es[i], let end = ef[i] else { updated[i] = a; continue }
            if a.status == .completed {
                a.earlyStart = start
                a.earlyFinish = end
                if let lateStart = ls[i], let lateFinish = lf[i] {
                    a.lateStart = lateStart
                    a.lateFinish = lateFinish
                }
                updated[i] = a
                continue
            }
            a.earlyStart = start
            a.earlyFinish = end
            a.remainingStart = start
            a.remainingFinish = end
            if !isSummary(i), let lateStart = ls[i], let lateFinish = lf[i] {
                a.lateStart = lateStart
                a.lateFinish = lateFinish
                a.remainingLateStart = lateStart
                a.remainingLateFinish = lateFinish
                let finishFloat = calendars[i].workingMinutes(from: end, to: lateFinish)
                let startFloat = a.status == .notStarted ? calendars[i].workingMinutes(from: start, to: lateStart) : finishFloat
                let float = switch options.floatType {
                case .finish: finishFloat
                case .start: startFloat
                case .smallest: min(startFloat, finishFloat)
                }
                a.totalFloatHours = Double(float) / 60
                a.freeFloatHours = freeFloat(i).map { Double($0) / 60 }
            }
            updated[i] = a
        }
        var project = project
        project.replace(activities: updated)
        project.dataDate = dataDate
        project.scheduledFinish = finish
        return RescheduledProject(project: project, loopLinks: loopLinks)
    }

    /// How far the activity could slip without moving any successor (or the project's finish, if it has none), in
    /// working minutes on its calendar.
    func freeFloat(_ i: Int, completedToo: Bool = false) -> Int? {
        guard let end = ef[i] else { return nil }
        var least = out[i].contains { !isSummary(to[$0]) } ? nil : projectFinish.map { calendars[i].workingMinutes(from: end, to: $0) }
        for k in out[i] where !isSummary(to[k]) && (completedToo || activities[to[k]].status != .completed) {
            guard let slack = linkFloat(i, k) else { continue }
            least = min(least ?? slack, slack)
        }
        return least.map { max(0, $0) }
    }

    /// The working minutes activity i could move on before link k would hold its successor back.
    func linkFloat(_ i: Int, _ k: Int) -> Int? {
        guard let start = es[i], let end = ef[i] else { return nil }
        let s = to[k]
        let (mine, theirs): (XerDate, XerDate?)
        switch links[k].type {
        case .finishToStart: (mine, theirs) = (lagged(end, k), es[s])
        case .startToStart: (mine, theirs) = (lagged(start, k), es[s])
        case .finishToFinish: (mine, theirs) = (lagged(end, k), ef[s])
        default: (mine, theirs) = (lagged(start, k), ef[s])
        }
        return theirs.map { calendars[i].workingMinutes(from: mine, to: $0) }
    }
}

/// How closely XerKit's scheduling reproduces the dates P6 worked out for a project: activity by activity, over the
/// open activities (not completed, level of effort or WBS summary).
public struct ScheduleCheck: Sendable, Codable {
    public let activities: Int
    /// Early start, early finish and late finish the same as P6's to the minute, and total float to within an hour.
    public let sameEarlyStart: Int
    public let sameEarlyFinish: Int
    public let sameLateFinish: Int
    public let sameTotalFloat: Int
    /// Open activities on the longest path in P6's export, in XerKit's, and in both.
    public let longestPathP6: Int
    public let longestPathXerKit: Int
    public let longestPathBoth: Int
    /// P6's finish and XerKit's.
    public let finishP6: XerDate?
    public let finishXerKit: XerDate?
    /// Links left out of XerKit's schedule because they close a loop.
    public let loopLinks: Int
    /// The Activity IDs of those whose early finish differs, latest-differing first.
    public let differentEarlyFinish: [String]
    /// The Activity IDs of those whose early start, early finish or late finish differs.
    public let different: [String]
    /// The Activity IDs of open activities whose dates in the export disagree with each other: P6's early start or
    /// finish isn't its remaining start or finish. P6 keeps the two the same when it schedules, so the export was
    /// probably changed after it was last scheduled, and no schedule can match both.
    public let p6Disagrees: [String]

    /// Whether XerKit reproduced P6's schedule for this programme exactly: every open activity's early start, early
    /// finish and late finish to the minute, and the finish. When it did, what XerKit works out from the programme
    /// (a time impact, a half-step) follows P6's own rules for it; when it didn't, `different` says where not.
    public var isExact: Bool {
        sameEarlyStart == activities && sameEarlyFinish == activities && sameLateFinish == activities
            && finishP6 == finishXerKit
    }

    /// One line for a report: exact, or how many activities differ.
    public var summary: String {
        (isExact ? "XerKit reproduces P6's dates for this programme exactly (\(activities) open activities)."
            : "XerKit's dates differ from P6's for \(different.count) of \(activities) open activities"
                + (finishP6 == finishXerKit ? "" : ", and for the finish") + ".")
            + (p6Disagrees.isEmpty ? "" : " P6's own early and remaining dates disagree for \(p6Disagrees.count) of them, "
                + "so the export was probably changed after P6 last scheduled it.")
    }
}

extension Project {
    /// Schedules the project again and compares the result with P6's own dates in the export.
    public func checkSchedule(options: SchedulingOptions? = nil) -> ScheduleCheck {
        let result = rescheduled(options: options)
        let own = result.project
        var counts = (all: 0, es: 0, ef: 0, lf: 0, tf: 0)
        var different: [(String, Int)] = []
        var anyDifferent: [String] = []
        var disagrees: [String] = []
        for (a, b) in zip(activities, own.activities)
        where a.status != .completed && a.type != .levelOfEffort && a.type != .wbsSummary {
            counts.all += 1
            if a.earlyStart == b.earlyStart { counts.es += 1 }
            if a.earlyFinish == b.earlyFinish { counts.ef += 1 } else {
                let gap = (b.earlyFinish?.minutes ?? 0) - (a.earlyFinish?.minutes ?? 0)
                different.append((a.code, abs(gap)))
            }
            if a.lateFinish == b.lateFinish { counts.lf += 1 }
            if a.earlyStart != b.earlyStart || a.earlyFinish != b.earlyFinish || a.lateFinish != b.lateFinish {
                anyDifferent.append(a.code)
            }
            if let x = a.totalFloatHours, let y = b.totalFloatHours, abs(x - y) <= 1 { counts.tf += 1 }
            if a.type == .task || a.type == .resourceDependent,
               a.remainingStart.map({ $0 != a.earlyStart }) ?? false || a.remainingFinish.map({ $0 != a.earlyFinish }) ?? false {
                disagrees.append(a.code)
            }
        }
        func path(_ list: [Activity]) -> Set<String> {
            Set(list.filter { $0.onLongestPath && $0.status != .completed && $0.type != .levelOfEffort && $0.type != .wbsSummary }.map(\.id))
        }
        let p6 = path(activities), mine = path(own.activities)
        return ScheduleCheck(
            activities: counts.all, sameEarlyStart: counts.es, sameEarlyFinish: counts.ef, sameLateFinish: counts.lf,
            sameTotalFloat: counts.tf, longestPathP6: p6.count, longestPathXerKit: mine.count,
            longestPathBoth: p6.intersection(mine).count, finishP6: scheduledFinish, finishXerKit: own.scheduledFinish,
            loopLinks: result.loopLinks.count,
            differentEarlyFinish: different.sorted { $0.1 > $1.1 }.map(\.0), different: anyDifferent,
            p6Disagrees: disagrees)
    }
}
