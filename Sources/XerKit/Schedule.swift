import Foundation

/// The projects in a P6 export, each with its activities, logic, calendars and WBS.
public struct Schedule: Sendable {
    public let version: String
    public let exportDate: String
    /// The projects the export was made of, in its order. Projects that are only referred to (by links to other
    /// projects) and were not exported themselves are left out, as are baselines.
    public let projects: [Project]
    /// Baselines exported with their projects (P6 can include them in an export since version 15).
    public let baselines: [Project]
    /// Every resource in the export, by its internal id.
    public let resources: [String: Resource]
    public let roles: [String: Role]
    public let curves: [String: ResourceCurve]
    /// The user-defined fields the export has, in its order.
    public let userFieldTypes: [UserFieldType]
    let userFields: [UserFieldKey: [String: UserFieldValue]]

    /// The user-defined fields of anything in the export, by its table and internal id: `userFields(of: "PROJWBS",
    /// id: wbs.id)`, say. Activities, assignments and projects carry their own as well.
    public func userFields(of table: String, id: String) -> [String: UserFieldValue] {
        userFields[UserFieldKey(table: table, id: id)] ?? [:]
    }

    public init(contentsOf url: URL) throws {
        try self.init(XerFile(contentsOf: url))
    }

    public init(_ file: XerFile) throws {
        version = file.version
        exportDate = file.exportDate
        // Exports made by other software than P6 sometimes have no PROJECT table: the projects are then the ones the
        // activities name.
        var projectTable = file[table: "PROJECT"]
        if projectTable == nil {
            var ids: [String] = []
            for row in file.rows("TASK") where !ids.contains(row["proj_id"] ?? "") { ids.append(row["proj_id"] ?? "") }
            guard !ids.isEmpty else { throw XerError.missingTable("PROJECT") }
            var writer = XerWriter(exportDate: file.exportDate)
            writer.setTable("PROJECT", fields: ["proj_id", "proj_short_name"],
                            rows: ids.map { [$0, $0.isEmpty ? "Project" : $0] })
            projectTable = try XerFile(data: writer.data(encoding: .utf8))[table: "PROJECT"]
        }
        guard let projectTable else { throw XerError.missingTable("PROJECT") }

        var calendars: [String: WorkCalendar] = [:]
        let calendarRows = Array(file.rows("CALENDAR"))
        let ownPatterns = Dictionary(calendarRows.compactMap { row in
            row.value("clndr_id").map { ($0, row["clndr_data"].flatMap(WorkPattern.init(p6:))) }
        }, uniquingKeysWith: { first, _ in first })
        let bases = Dictionary(calendarRows.compactMap { row in
            row.value("clndr_id").flatMap { id in row.value("base_clndr_id").map { (id, $0) } }
        }, uniquingKeysWith: { first, _ in first })
        /// A calendar that inherits from a global calendar takes that calendar's holidays and exceptions on every
        /// day it doesn't change itself; its working week stays its own.
        func pattern(_ id: String, seen: Set<String> = []) -> WorkPattern? {
            guard let own = ownPatterns[id] ?? nil else { return nil }
            guard let base = bases[id], base != id, !seen.contains(base),
                  let inherited = pattern(base, seen: seen.union([id])) else { return own }
            return WorkPattern(week: own.week, exceptions: inherited.exceptions.merging(own.exceptions) { _, mine in mine })
        }
        for row in calendarRows {
            guard let id = row.value("clndr_id") else { continue }
            calendars[id] = WorkCalendar(
                id: id, name: row.value("clndr_name") ?? id, projectID: row.value("proj_id"),
                isDefault: row.flag("default_flag"), hoursPerDay: row.number("day_hr_cnt"),
                hoursPerWeek: row.number("week_hr_cnt"), definition: row["clndr_data"] ?? "",
                pattern: pattern(id), baseCalendarID: bases[id])
        }

        var codeValues: [String: ActivityCodeValue] = [:]
        var valuesByType: [String: [(Int, ActivityCodeValue)]] = [:]
        let typeNames = Dictionary(file.rows("ACTVTYPE").compactMap { row in
            row.value("actv_code_type_id").map { ($0, row.value("actv_code_type") ?? $0) }
        }, uniquingKeysWith: { first, _ in first })
        for row in file.rows("ACTVCODE") {
            guard let id = row.value("actv_code_id"), let type = row.value("actv_code_type_id") else { continue }
            let value = ActivityCodeValue(type: typeNames[type] ?? type, value: row.value("short_name") ?? id,
                                          description: row["actv_code_name"] ?? "")
            codeValues[id] = value
            valuesByType[type, default: []].append((Int(row.value("seq_num") ?? "") ?? 0, value))
        }
        let codeTypes = file.rows("ACTVTYPE").compactMap { row -> ActivityCodeType? in
            guard let id = row.value("actv_code_type_id") else { return nil }
            return ActivityCodeType(id: id, name: typeNames[id] ?? id, scope: row.value("actv_code_type_scope") ?? "",
                                    projectID: row.value("proj_id"),
                                    values: (valuesByType[id] ?? []).sorted { $0.0 < $1.0 }.map(\.1))
        }
        var codesByActivity: [String: [String: ActivityCodeValue]] = [:]
        for row in file.rows("TASKACTV") {
            guard let task = row.value("task_id"), let value = row.value("actv_code_id").flatMap({ codeValues[$0] })
            else { continue }
            codesByActivity[task, default: [:]][value.type] = value
        }

        // User-defined fields: activities' values go on the activities; the rest are looked up by table and id.
        var userFieldTypes: [String: UserFieldType] = [:]
        var userFieldOrder: [String] = []
        for row in file.rows("UDFTYPE") {
            guard let id = row.value("udf_type_id") else { continue }
            userFieldTypes[id] = UserFieldType(
                id: id, table: row.value("table_name") ?? "",
                title: row.value("udf_type_label") ?? row.value("udf_type_name") ?? id,
                dataType: row.value("logical_data_type") ?? "")
            userFieldOrder.append(id)
        }
        self.userFieldTypes = userFieldOrder.compactMap { userFieldTypes[$0] }
        let userFieldCodes = Dictionary(file.rows("UDFCODE").compactMap { row in
            row.value("udf_code_id").map { ($0, row.value("short_name") ?? row.value("udf_code_name") ?? $0) }
        }, uniquingKeysWith: { first, _ in first })
        var userFields: [UserFieldKey: [String: UserFieldValue]] = [:]
        for row in file.rows("UDFVALUE") {
            guard let typeID = row.value("udf_type_id"), let owner = row.value("fk_id") else { continue }
            let type = userFieldTypes[typeID]
            guard let value = UserFieldValue(row, type: type, codes: userFieldCodes) else { continue }
            userFields[UserFieldKey(table: type?.table ?? "", id: owner), default: [:]][type?.title ?? typeID] = value
        }
        self.userFields = userFields

        func prices(_ row: XerRow) -> [Double] {
            ["cost_per_qty", "cost_per_qty2", "cost_per_qty3", "cost_per_qty4", "cost_per_qty5"].map { row.number($0) ?? 0 }
        }
        var rolePrices: [String: [Double]] = [:]
        for row in file.rows("ROLERATE") {
            guard let role = row.value("role_id") else { continue }
            rolePrices[role] = prices(row)
        }
        var roles: [String: Role] = [:]
        for row in file.rows("ROLES") {
            guard let id = row.value("role_id") else { continue }
            roles[id] = Role(id: id, code: row.value("role_short_name") ?? id, name: row["role_name"] ?? "",
                             parentID: row.value("parent_role_id"), prices: rolePrices[id] ?? [])
        }
        self.roles = roles

        var curves: [String: ResourceCurve] = [:]
        for row in file.rows("RSRCCURVDATA") {
            guard let id = row.value("curv_id") else { continue }
            curves[id] = ResourceCurve(id: id, name: row["curv_name"] ?? id, isDefault: row.flag("default_flag"),
                                       percentages: (0...20).map { row.number("pct_usage_\($0)") ?? 0 })
        }
        self.curves = curves

        var rates: [String: [ResourceRate]] = [:]
        for row in file.rows("RSRCRATE") {
            guard let resource = row.value("rsrc_id") else { continue }
            rates[resource, default: []].append(ResourceRate(start: row.date("start_date"), prices: prices(row),
                                                             maxUnitsPerHour: row.number("max_qty_per_hr")))
        }
        var resources: [String: Resource] = [:]
        for row in file.rows("RSRC") {
            guard let id = row.value("rsrc_id") else { continue }
            let dated = (rates[id] ?? []).sorted { ($0.start ?? XerDate(minutes: .min)) < ($1.start ?? XerDate(minutes: .min)) }
            resources[id] = Resource(id: id, code: row.value("rsrc_short_name") ?? id,
                                     name: row["rsrc_name"] ?? "", type: row.value("rsrc_type") ?? "",
                                     calendarID: row.value("clndr_id"), parentID: row.value("parent_rsrc_id"),
                                     rates: dated)
        }
        self.resources = resources
        var assignmentsByActivity: [String: [ResourceAssignment]] = [:]
        for row in file.rows("TASKRSRC") {
            let resource = row.value("rsrc_id"), role = row.value("role_id")
            guard let task = row.value("task_id"), resource != nil || role != nil else { continue }
            func n(_ field: String) -> Double { row.number(field) ?? 0 }
            let id = row.value("taskrsrc_id") ?? ""
            let curve = row.value("curv_id")
            assignmentsByActivity[task, default: []].append(ResourceAssignment(
                id: id, resourceID: resource, resourceCode: resource.map { resources[$0]?.code ?? "[\($0)]" },
                roleID: role, roleCode: role.map { roles[$0]?.code ?? "[\($0)]" },
                curveID: curve, curveName: curve.map { curves[$0]?.name ?? "[\($0)]" },
                budgetedUnits: n("target_qty"), actualUnits: n("act_reg_qty") + n("act_ot_qty"),
                remainingUnits: n("remain_qty"), budgetedCost: n("target_cost"),
                actualCost: n("act_reg_cost") + n("act_ot_cost"), remainingCost: n("remain_cost"),
                pricePerUnit: row.number("cost_per_qty"), rateType: row.value("rate_type"),
                rateSource: row.value("cost_per_qty_source_type"),
                actualStart: row.date("act_start_date"), actualFinish: row.date("act_end_date"),
                remainingStart: row.date("restart_date"), remainingFinish: row.date("reend_date"),
                plannedStart: row.date("target_start_date"), plannedFinish: row.date("target_end_date"),
                userFields: userFields[UserFieldKey(table: "TASKRSRC", id: id)] ?? [:]))
        }

        let records = RecordTables(file)

        // Links can reach activities in other projects of the same export, so codes are looked up file-wide.
        var codes: [String: String] = [:]
        var activitiesByProject: [String: [Activity]] = [:]
        for row in file.rows("TASK") {
            guard let id = row.value("task_id"),
                  var activity = Activity(row, codes: codesByActivity[id] ?? [:], assignments: assignmentsByActivity[id] ?? [],
                                          userFields: userFields[UserFieldKey(table: "TASK", id: id)] ?? [:])
            else { continue }
            activity.notes = records.notes[id] ?? []
            activity.expenses = records.expenses[id] ?? []
            activity.steps = records.steps[id] ?? []
            codes[activity.id] = activity.code
            activitiesByProject[row.value("proj_id") ?? "", default: []].append(activity)
        }

        var relationshipsByProject: [String: [Relationship]] = [:]
        for row in file.rows("TASKPRED") {
            guard let successor = row.value("task_id"), let predecessor = row.value("pred_task_id") else { continue }
            let project = row.value("proj_id") ?? ""
            let predecessorProject = row.value("pred_proj_id") ?? project
            relationshipsByProject[project, default: []].append(Relationship(
                id: row.value("task_pred_id") ?? "", predecessorID: predecessor, successorID: successor,
                predecessorCode: codes[predecessor] ?? "[\(predecessor)]", successorCode: codes[successor] ?? "[\(successor)]",
                type: RelationshipType(rawValue: row.value("pred_type") ?? "PR_FS"),
                lagHours: row.number("lag_hr_cnt") ?? 0, isExternal: predecessorProject != project))
        }

        var wbsByProject: [String: [WBSNode]] = [:]
        for row in file.rows("PROJWBS") {
            guard let id = row.value("wbs_id") else { continue }
            wbsByProject[row.value("proj_id") ?? "", default: []].append(WBSNode(
                id: id, parentID: row.value("parent_wbs_id"), code: row.value("wbs_short_name") ?? "",
                name: row.value("wbs_name") ?? "", isProjectNode: row.flag("proj_node_flag"),
                sequence: Int(row.value("seq_num") ?? "") ?? 0))
        }

        var options: [String: SchedulingOptions] = [:]
        for row in file.rows("SCHEDOPTIONS") {
            guard let project = row.value("proj_id") else { continue }
            options[project] = SchedulingOptions(p6: row)
        }

        var projects: [Project] = []
        var baselines: [Project] = []
        for row in projectTable {
            // Some exports made by other software leave the project's id empty, on its activities too.
            guard row.value("export_flag") != "N" else { continue }
            let id = row["proj_id"] ?? ""
            let own = calendars.filter { $0.value.projectID == nil || $0.value.projectID == id }
            let wbs: [WBSNode] = wbsByProject[id] ?? []
            let activities: [Activity] = activitiesByProject[id] ?? []
            let relationships: [Relationship] = relationshipsByProject[id] ?? []
            let types = codeTypes.filter { $0.scope != "AS_Project" || $0.projectID == id }
            let project = Project(
                id: id, code: row.value("proj_short_name") ?? id, row: row, calendars: own, wbs: wbs,
                activities: activities, relationships: relationships, options: options[id] ?? SchedulingOptions(),
                activityCodeTypes: types, resources: resources, roles: roles, curves: curves,
                userFields: userFields[UserFieldKey(table: "PROJECT", id: id)] ?? [:],
                records: records.records(of: id, wbs: wbs))
            // A baseline is kept in P6 as a project that isn't one: project_flag N, pointing at its original.
            if project.isBaseline { baselines.append(project) } else { projects.append(project) }
        }
        self.projects = projects
        self.baselines = baselines
    }

    /// A project's baseline, if the export includes it: the one the project names as its project baseline, else
    /// the latest made from it.
    public func baseline(of project: Project) -> Project? {
        if let id = project.baselineID, let named = baselines.first(where: { $0.id == id }) { return named }
        return baselines.last { $0.originalProjectID == project.id }
    }

    /// The project with this code (P6's project ID, such as "TRA-R08").
    public func project(code: String) -> Project? { projects.first { $0.code == code } }
}

struct UserFieldKey: Hashable, Sendable {
    let table: String
    let id: String
}

/// One project: its dates, activities and the logic between them.
public struct Project: Sendable {
    public let id: String
    /// P6's project ID ("proj_short_name").
    public let code: String
    /// The project's name, which P6 keeps on the WBS's top node.
    public let name: String?
    /// The data date: the point up to which progress has been recorded and from which the rest is scheduled.
    public internal(set) var dataDate: XerDate?
    public let plannedStart: XerDate?
    /// The finish P6 worked out when it last scheduled the project.
    public internal(set) var scheduledFinish: XerDate?
    /// The project's own "must finish by" date, if it has one.
    public internal(set) var mustFinishBy: XerDate?
    public let criticalPath: CriticalPathRule
    public let defaultCalendarID: String?
    /// The calendars the project can use: its own and the global ones.
    public let calendars: [String: WorkCalendar]
    public let wbs: [String: WBSNode]
    public internal(set) var activities: [Activity]
    public internal(set) var relationships: [Relationship]
    /// How P6 was set to schedule the project (its Schedule Options).
    public internal(set) var schedulingOptions: SchedulingOptions
    /// Which calendar a relationship's lag is counted on.
    public var lagCalendar: LagCalendar { schedulingOptions.lagCalendar }
    /// The activity codes the project can use: global, EPS and its own.
    public let activityCodeTypes: [ActivityCodeType]
    /// Every resource in the export, by its internal id.
    public let resources: [String: Resource]
    public let roles: [String: Role]
    public let curves: [String: ResourceCurve]
    /// The project's own user-defined fields, by their titles.
    public let userFields: [String: UserFieldValue]
    /// Its issues, risks, documents and WBS notebook entries.
    public internal(set) var records: [ProjectRecord]
    /// This is a baseline, not a project of its own.
    public let isBaseline: Bool
    /// For a baseline, the project it was made from.
    public let originalProjectID: String?
    /// The project's own baseline, by id ("sum_base_proj_id"), which may or may not be in the export.
    public let baselineID: String?
    let wbsPaths: [String: String]
    var indexByID: [String: Int]
    var indexByCode: [String: Int]

    init(id: String, code: String, row: XerRow, calendars: [String: WorkCalendar], wbs: [WBSNode],
         activities: [Activity], relationships: [Relationship], options: SchedulingOptions = SchedulingOptions(),
         activityCodeTypes: [ActivityCodeType] = [], resources: [String: Resource] = [:],
         roles: [String: Role] = [:], curves: [String: ResourceCurve] = [:], userFields: [String: UserFieldValue] = [:],
         records: [ProjectRecord] = []) {
        self.id = id
        self.records = records
        self.roles = roles
        self.curves = curves
        self.userFields = userFields
        self.activityCodeTypes = activityCodeTypes
        self.resources = resources
        isBaseline = row.value("project_flag") == "N"
        originalProjectID = row.value("orig_proj_id")
        baselineID = row.value("sum_base_proj_id")
        self.code = code
        name = wbs.first(where: \.isProjectNode)?.name
        dataDate = row.date("last_recalc_date")
        plannedStart = row.date("plan_start_date")
        mustFinishBy = row.date("plan_end_date")
        defaultCalendarID = row.value("clndr_id")
        criticalPath = row.value("critical_path_type") == "CT_DrivPath"
            ? .longestPath : .totalFloat(atMostHours: row.number("critical_drtn_hr_cnt") ?? 0)
        self.calendars = calendars
        self.wbs = Dictionary(wbs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.activities = activities
        self.relationships = relationships
        schedulingOptions = options
        indexByID = Dictionary(activities.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        indexByCode = Dictionary(activities.enumerated().map { ($1.code, $0) }, uniquingKeysWith: { first, _ in first })
        wbsPaths = Self.paths(self.wbs)
        scheduledFinish = row.date("scd_end_date")
            ?? activities.compactMap(\.finish).max()
    }

    /// Sets the activities and links, as when the project is rescheduled or work is added to it.
    mutating func replace(activities: [Activity], relationships: [Relationship]? = nil) {
        self.activities = activities
        if let relationships { self.relationships = relationships }
        indexByID = Dictionary(activities.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        indexByCode = Dictionary(activities.enumerated().map { ($1.code, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public func activity(id: String) -> Activity? { indexByID[id].map { activities[$0] } }
    public func activity(code: String) -> Activity? { indexByCode[code].map { activities[$0] } }

    /// The WBS an activity sits in, as its codes from the top down ("BLD.L2.MEP"), without the project's own node.
    public func wbsPath(_ id: String?) -> String? { id.flatMap { wbsPaths[$0] } }

    /// The hours in a working day on an activity's calendar (8 when the calendar doesn't say), which turn P6's
    /// hours into the days its users see.
    public func hoursPerDay(for activity: Activity) -> Double { hoursPerDay(calendar: activity.calendarID) }

    public func hoursPerDay(calendar id: String?) -> Double {
        if let id, let hours = calendars[id]?.hoursPerDay, hours > 0 { return hours }
        if let id = defaultCalendarID, let hours = calendars[id]?.hoursPerDay, hours > 0 { return hours }
        return 8
    }

    public func calendarName(_ id: String?) -> String? { id.map { calendars[$0]?.name ?? $0 } }

    /// Working days from one moment to another on a calendar (the project's default if none is given): negative
    /// if the second is earlier, and nil if the calendar's working time can't be read.
    public func workingDays(from start: XerDate, to end: XerDate, calendar id: String? = nil) -> Double? {
        guard let calendar = (id.flatMap { calendars[$0] }) ?? defaultCalendarID.flatMap({ calendars[$0] }),
              let pattern = calendar.pattern else { return nil }
        return Double(pattern.workingMinutes(from: start, to: end)) / (hoursPerDay(calendar: calendar.id) * 60)
    }

    /// Whether a relationship drives its successor: the predecessor's date, with the lag, meets the successor's to
    /// within an hour of working time on the successor's calendar (P6 doesn't export which links drive). An
    /// activity's actual dates are taken as fixed, so links into its finished part drive nothing.
    public func drives(_ relationship: Relationship) -> Bool {
        guard let predecessor = activity(id: relationship.predecessorID),
              let successor = activity(id: relationship.successorID) else { return false }
        let fromStart = relationship.type == .startToStart || relationship.type == .startToFinish
        let toFinish = relationship.type == .finishToFinish || relationship.type == .startToFinish
        if toFinish ? successor.actualFinish != nil : successor.actualStart != nil { return false }
        guard let from = fromStart ? predecessor.start : predecessor.finish,
              let to = toFinish ? successor.finish : successor.start else { return false }
        let calendar = calendars[successor.calendarID ?? ""] ?? defaultCalendarID.flatMap { calendars[$0] }
        let gap: Double
        if let pattern = calendar?.pattern {
            gap = Double(pattern.workingMinutes(from: from, to: to)) / 60
        } else {
            gap = to.days(since: from) * hoursPerDay(for: successor)
        }
        return abs(gap - relationship.lagHours) <= 1
    }

    /// Working days on an activity's calendar.
    public func workingDays(from start: XerDate, to end: XerDate, for activity: Activity) -> Double? {
        workingDays(from: start, to: end, calendar: activity.calendarID)
    }

    /// The hours in a working day on the calendar a relationship's lag is counted on.
    public func hoursPerDay(forLagOf relationship: Relationship) -> Double {
        switch lagCalendar {
        case .successor: activity(id: relationship.successorID).map(hoursPerDay(for:)) ?? hoursPerDay(calendar: nil)
        case .predecessor: activity(id: relationship.predecessorID).map(hoursPerDay(for:)) ?? hoursPerDay(calendar: nil)
        case .projectDefault: hoursPerDay(calendar: nil)
        case .twentyFourHour: 24
        }
    }

    /// Whether P6 would show an activity as critical, by the project's own rule: total float at or below its
    /// threshold, or on the longest path. Completed activities have no float and are never critical; nor are
    /// level-of-effort and WBS summary activities, which only follow the work they span.
    public func isCritical(_ activity: Activity) -> Bool {
        guard activity.status != .completed, activity.type != .levelOfEffort, activity.type != .wbsSummary
        else { return false }
        switch criticalPath {
        case .longestPath: return activity.onLongestPath
        case .totalFloat(let threshold): return activity.totalFloatHours.map { $0 <= threshold } ?? false
        }
    }

    public var criticalActivities: [Activity] { activities.filter(isCritical) }

    /// The longest path to the project's finish, in order of start: the activities P6 marked as on it when it last
    /// scheduled the project, or, where none are marked, the paths traced back from the open activities finishing
    /// last through the links that drive (`drives(_:)`), which can miss links P6 would count.
    public var longestPath: [Activity] {
        let marked = activities.filter(\.onLongestPath)
        return (marked.isEmpty ? tracedLongestPath : marked).sorted(by: Self.byStart)
    }

    /// Whether `longestPath` was traced, because the export marks none.
    public var longestPathIsTraced: Bool { !activities.contains(where: \.onLongestPath) }

    var tracedLongestPath: [Activity] {
        let open = activities.filter { $0.status != .completed && $0.type != .levelOfEffort && $0.type != .wbsSummary }
        // Every open activity finishing last (to within an hour) ends the path: one alone may have no predecessor.
        guard let latest = open.compactMap(\.finish).max() else { return [] }
        let ends = open.filter { ($0.finish.map { latest.days(since: $0) } ?? .infinity) * 24 <= 1 }
        var into: [String: [Relationship]] = [:]
        for relationship in relationships where drives(relationship) {
            into[relationship.successorID, default: []].append(relationship)
        }
        var seen = Set(ends.map(\.id)), queue = ends.map(\.id)
        while let id = queue.popLast() {
            for relationship in into[id] ?? [] where seen.insert(relationship.predecessorID).inserted {
                queue.append(relationship.predecessorID)
            }
        }
        return seen.compactMap { activity(id: $0) }
    }

    static func byStart(_ a: Activity, _ b: Activity) -> Bool {
        switch (a.start, b.start) {
        case let (x?, y?) where x != y: x < y
        case (nil, _?): false
        case (_?, nil): true
        default: a.code.localizedStandardCompare(b.code) == .orderedAscending
        }
    }

    static func paths(_ wbs: [String: WBSNode]) -> [String: String] {
        var paths: [String: String] = [:]
        for id in wbs.keys {
            var codes: [String] = []
            var seen: Set<String> = []
            var node = wbs[id]
            while let current = node, !current.isProjectNode, seen.insert(current.id).inserted {
                codes.append(current.code)
                node = current.parentID.flatMap { wbs[$0] }
            }
            paths[id] = codes.reversed().joined(separator: ".")
        }
        return paths
    }
}

/// How a project decides which activities are critical (Schedule Options in P6).
public enum CriticalPathRule: Sendable, Hashable, CustomStringConvertible {
    /// Total float at or below a number of hours (0 unless the project says otherwise).
    case totalFloat(atMostHours: Double)
    /// On the longest path.
    case longestPath

    public var description: String {
        switch self {
        case .longestPath: "longest path"
        case .totalFloat(let hours): hours == 0 ? "total float of 0 or less" : "total float of \(hours)h or less"
        }
    }
}

/// The calendar a relationship's lag is counted on (Schedule Options in P6).
public enum LagCalendar: Sendable, Hashable {
    case successor, predecessor, projectDefault, twentyFourHour

    init(p6 value: String?) {
        let value = value?.lowercased() ?? ""
        // P6's own default, which it uses when an export carries no setting, is the predecessor's calendar.
        if value.contains("succ") { self = .successor }
        else if value.contains("24") { self = .twentyFourHour }
        else if value.contains("proj") { self = .projectDefault }
        else { self = .predecessor }
    }
}

public struct Activity: Sendable, Hashable {
    public internal(set) var id: String
    /// The Activity ID people see ("task_code"): what activities are matched by between programmes.
    public internal(set) var code: String
    public internal(set) var name: String
    public internal(set) var type: ActivityType
    public internal(set) var status: ActivityStatus
    public internal(set) var wbsID: String?
    public internal(set) var calendarID: String?
    /// Original duration, in hours (P6 keeps every duration and float in hours).
    public internal(set) var originalDurationHours: Double?
    public internal(set) var remainingDurationHours: Double?
    /// Total float in hours; none for a completed activity.
    public internal(set) var totalFloatHours: Double?
    public internal(set) var freeFloatHours: Double?
    public internal(set) var actualStart: XerDate?
    public internal(set) var actualFinish: XerDate?
    public internal(set) var earlyStart: XerDate?
    public internal(set) var earlyFinish: XerDate?
    public internal(set) var lateStart: XerDate?
    public internal(set) var lateFinish: XerDate?
    /// The planned dates ("target" in P6's tables).
    public internal(set) var plannedStart: XerDate?
    public internal(set) var plannedFinish: XerDate?
    /// Remaining early dates: where the rest of an in-progress activity is scheduled.
    public internal(set) var remainingStart: XerDate?
    public internal(set) var remainingFinish: XerDate?
    public internal(set) var primaryConstraint: Constraint?
    public internal(set) var secondaryConstraint: Constraint?
    public internal(set) var onLongestPath: Bool
    public internal(set) var physicalPercentComplete: Double?
    /// When the work is now expected to finish, which P6 can schedule the rest of an in-progress activity to.
    public internal(set) var expectedFinish: XerDate?
    /// Work stopped on and restarted on, for an in-progress activity.
    public internal(set) var suspendDate: XerDate?
    public internal(set) var resumeDate: XerDate?
    /// Dates from links to activities in other projects not in the export, kept by P6 to schedule from.
    public internal(set) var externalEarlyStart: XerDate?
    public internal(set) var externalLateFinish: XerDate?
    /// Remaining late dates: the latest the rest of an in-progress activity can be done in.
    public internal(set) var remainingLateStart: XerDate?
    public internal(set) var remainingLateFinish: XerDate?
    /// The activity's codes, by the code's name.
    public internal(set) var codes: [String: ActivityCodeValue]
    public internal(set) var assignments: [ResourceAssignment]
    /// The activity's user-defined fields, by their titles.
    public internal(set) var userFields: [String: UserFieldValue]
    /// Its notebook entries, expenses and steps.
    public internal(set) var notes: [Note] = []
    public internal(set) var expenses: [Expense] = []
    public internal(set) var steps: [Step] = []

    init?(_ row: XerRow, codes: [String: ActivityCodeValue] = [:], assignments: [ResourceAssignment] = [],
          userFields: [String: UserFieldValue] = [:]) {
        self.codes = codes
        self.userFields = userFields
        self.assignments = assignments
        guard let id = row.value("task_id") else { return nil }
        self.id = id
        code = row.value("task_code") ?? id
        name = row["task_name"] ?? ""
        type = ActivityType(rawValue: row.value("task_type") ?? "TT_Task")
        status = ActivityStatus(rawValue: row.value("status_code") ?? "TK_NotStart")
        wbsID = row.value("wbs_id")
        calendarID = row.value("clndr_id")
        originalDurationHours = row.number("target_drtn_hr_cnt")
        remainingDurationHours = row.number("remain_drtn_hr_cnt")
        totalFloatHours = row.number("total_float_hr_cnt")
        freeFloatHours = row.number("free_float_hr_cnt")
        actualStart = row.date("act_start_date")
        actualFinish = row.date("act_end_date")
        earlyStart = row.date("early_start_date")
        earlyFinish = row.date("early_end_date")
        lateStart = row.date("late_start_date")
        lateFinish = row.date("late_end_date")
        plannedStart = row.date("target_start_date")
        plannedFinish = row.date("target_end_date")
        remainingStart = row.date("restart_date")
        remainingFinish = row.date("reend_date")
        primaryConstraint = Constraint(type: row.value("cstr_type"), date: row.date("cstr_date"))
        secondaryConstraint = Constraint(type: row.value("cstr_type2"), date: row.date("cstr_date2"))
        onLongestPath = row.flag("driving_path_flag")
        physicalPercentComplete = row.number("phys_complete_pct")
        expectedFinish = row.date("expect_end_date")
        suspendDate = row.date("suspend_date")
        resumeDate = row.date("resume_date")
        externalEarlyStart = row.date("external_early_start_date")
        externalLateFinish = row.date("external_late_end_date")
        remainingLateStart = row.date("rem_late_start_date")
        remainingLateFinish = row.date("rem_late_end_date")
    }

    public init(id: String, code: String, name: String, type: ActivityType = .task,
                status: ActivityStatus = .notStarted, wbsID: String? = nil, calendarID: String? = nil,
                originalDurationHours: Double? = nil, remainingDurationHours: Double? = nil,
                totalFloatHours: Double? = nil, freeFloatHours: Double? = nil,
                actualStart: XerDate? = nil, actualFinish: XerDate? = nil,
                earlyStart: XerDate? = nil, earlyFinish: XerDate? = nil,
                lateStart: XerDate? = nil, lateFinish: XerDate? = nil,
                plannedStart: XerDate? = nil, plannedFinish: XerDate? = nil,
                remainingStart: XerDate? = nil, remainingFinish: XerDate? = nil,
                primaryConstraint: Constraint? = nil, secondaryConstraint: Constraint? = nil,
                onLongestPath: Bool = false, physicalPercentComplete: Double? = nil,
                codes: [String: ActivityCodeValue] = [:], assignments: [ResourceAssignment] = [],
                userFields: [String: UserFieldValue] = [:], notes: [Note] = [], expenses: [Expense] = [],
                steps: [Step] = []) {
        self.notes = notes
        self.expenses = expenses
        self.steps = steps
        self.codes = codes
        self.userFields = userFields
        self.assignments = assignments
        self.id = id
        self.code = code
        self.name = name
        self.type = type
        self.status = status
        self.wbsID = wbsID
        self.calendarID = calendarID
        self.originalDurationHours = originalDurationHours
        self.remainingDurationHours = remainingDurationHours
        self.totalFloatHours = totalFloatHours
        self.freeFloatHours = freeFloatHours
        self.actualStart = actualStart
        self.actualFinish = actualFinish
        self.earlyStart = earlyStart
        self.earlyFinish = earlyFinish
        self.lateStart = lateStart
        self.lateFinish = lateFinish
        self.plannedStart = plannedStart
        self.plannedFinish = plannedFinish
        self.remainingStart = remainingStart
        self.remainingFinish = remainingFinish
        self.primaryConstraint = primaryConstraint
        self.secondaryConstraint = secondaryConstraint
        self.onLongestPath = onLongestPath
        self.physicalPercentComplete = physicalPercentComplete
    }

    /// The start P6 shows: the actual start once there is one, else the early start.
    public var start: XerDate? { actualStart ?? earlyStart ?? remainingStart ?? plannedStart }
    /// The finish P6 shows: the actual finish once there is one, else the early finish.
    public var finish: XerDate? { actualFinish ?? earlyFinish ?? remainingFinish ?? plannedFinish }
    public var isMilestone: Bool { type == .startMilestone || type == .finishMilestone }
}

public struct Relationship: Sendable, Hashable {
    public let id: String
    public let predecessorID: String
    public let successorID: String
    /// The Activity IDs at each end, or the internal id in brackets for an activity that isn't in the export.
    public let predecessorCode: String
    public let successorCode: String
    public let type: RelationshipType
    public let lagHours: Double
    /// The predecessor is in another project.
    public let isExternal: Bool

    public init(id: String, predecessorID: String, successorID: String, predecessorCode: String,
                successorCode: String, type: RelationshipType = .finishToStart, lagHours: Double = 0,
                isExternal: Bool = false) {
        self.id = id
        self.predecessorID = predecessorID
        self.successorID = successorID
        self.predecessorCode = predecessorCode
        self.successorCode = successorCode
        self.type = type
        self.lagHours = lagHours
        self.isExternal = isExternal
    }
}

public struct WorkCalendar: Sendable, Hashable {
    public let id: String
    public let name: String
    /// The project the calendar belongs to; none for a global calendar.
    public let projectID: String?
    public let isDefault: Bool
    public let hoursPerDay: Double?
    public let hoursPerWeek: Double?
    /// P6's own description of the working week and its exceptions, kept as written.
    public let definition: String
    /// The working week and its exceptions, read from the definition, with the holidays and exceptions inherited
    /// from the base calendar on the days this calendar doesn't change; nil if it can't be read.
    public let pattern: WorkPattern?
    /// The global calendar this calendar inherits holidays and exceptions from, if any.
    public var baseCalendarID: String? = nil
}

public struct WBSNode: Sendable, Hashable {
    public let id: String
    public let parentID: String?
    public let code: String
    public let name: String
    /// The top node, which stands for the project itself.
    public let isProjectNode: Bool
    public let sequence: Int
}

public struct Constraint: Sendable, Hashable, CustomStringConvertible {
    public let type: ConstraintType
    public let date: XerDate?

    init?(type: String?, date: XerDate?) {
        guard let type else { return nil }
        self.type = ConstraintType(rawValue: type)
        self.date = date
    }

    public init(_ type: ConstraintType, date: XerDate?) {
        self.type = type
        self.date = date
    }

    public var description: String { date.map { "\(type.label) \($0.dayText)" } ?? type.label }
}

/// P6's codes for the things it names in its tables, with a label for each; codes this doesn't know are kept.
public protocol P6Code: RawRepresentable, Hashable, Sendable, CustomStringConvertible where RawValue == String {
    static var labels: [String: String] { get }
}

extension P6Code {
    public var label: String { Self.labels[rawValue] ?? rawValue }
    public var description: String { label }
}

public struct ActivityType: P6Code {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let task = Self(rawValue: "TT_Task")
    public static let resourceDependent = Self(rawValue: "TT_Rsrc")
    public static let startMilestone = Self(rawValue: "TT_Mile")
    public static let finishMilestone = Self(rawValue: "TT_FinMile")
    public static let levelOfEffort = Self(rawValue: "TT_LOE")
    public static let wbsSummary = Self(rawValue: "TT_WBS")
    public static let labels = [
        "TT_Task": "Task dependent", "TT_Rsrc": "Resource dependent", "TT_Mile": "Start milestone",
        "TT_FinMile": "Finish milestone", "TT_LOE": "Level of effort", "TT_WBS": "WBS summary",
    ]
}

public struct ActivityStatus: P6Code {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let notStarted = Self(rawValue: "TK_NotStart")
    public static let inProgress = Self(rawValue: "TK_Active")
    public static let completed = Self(rawValue: "TK_Complete")
    public static let labels = ["TK_NotStart": "Not started", "TK_Active": "In progress", "TK_Complete": "Completed"]
}

public struct RelationshipType: P6Code {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let finishToStart = Self(rawValue: "PR_FS")
    public static let startToStart = Self(rawValue: "PR_SS")
    public static let finishToFinish = Self(rawValue: "PR_FF")
    public static let startToFinish = Self(rawValue: "PR_SF")
    public static let labels = ["PR_FS": "FS", "PR_SS": "SS", "PR_FF": "FF", "PR_SF": "SF"]
}

public struct ConstraintType: P6Code {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let startOn = Self(rawValue: "CS_MSO")
    public static let startOnOrBefore = Self(rawValue: "CS_MSOB")
    public static let startOnOrAfter = Self(rawValue: "CS_MSOA")
    public static let finishOn = Self(rawValue: "CS_MEO")
    public static let finishOnOrBefore = Self(rawValue: "CS_MEOB")
    public static let finishOnOrAfter = Self(rawValue: "CS_MEOA")
    public static let asLateAsPossible = Self(rawValue: "CS_ALAP")
    public static let mandatoryStart = Self(rawValue: "CS_MANDSTART")
    public static let mandatoryFinish = Self(rawValue: "CS_MANDFIN")
    public static let labels = [
        "CS_MSO": "Start on", "CS_MSOB": "Start on or before", "CS_MSOA": "Start on or after",
        "CS_MEO": "Finish on", "CS_MEOB": "Finish on or before", "CS_MEOA": "Finish on or after",
        "CS_ALAP": "As late as possible", "CS_MANDSTART": "Mandatory start", "CS_MANDFIN": "Mandatory finish",
    ]
}
