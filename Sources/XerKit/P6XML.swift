import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Reading P6's XML export (`APIBusinessObjects`, Oracle's p6apibo schema) by turning it into the tables an XER export
/// has, so that everything read from an XER file is read from XML the same way.
///
/// Element names follow the schema as MPXJ's generated classes give it (namespaces are ignored, as the version in
/// them changes with each release). Durations, float and lags are in hours in both formats. A calendar's work times
/// give their last working minute (08:00 to 11:59), so a minute is added to each finish; an exception worked from
/// 00:00 to 23:59 is a day off, as P6 writes one.
enum P6XML {
    static func isXML(_ bytes: [UInt8]) -> Bool {
        var i = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[i]) { i += 1 }
        return i < bytes.count && bytes[i] == UInt8(ascii: "<")
    }

    static func xer(from data: Data) throws -> Data {
        let root = try Element.parse(data)
        guard root.name == "APIBusinessObjects" else { throw XerError.notXer }
        return Converter(root).writer.data(encoding: .utf8)
    }

    /// An element of the document, by its local name, with its text and children.
    final class Element {
        let name: String
        var text = ""
        var children: [Element] = []

        init(name: String) { self.name = name }

        func child(_ name: String) -> Element? { children.first { $0.name == name } }
        func all(_ name: String) -> [Element] { children.filter { $0.name == name } }
        /// A child's text as written, spaces at either end included (P6 keeps them, in codes and names); nil if it's
        /// missing or empty, or only the white space between a container's elements.
        func value(_ name: String) -> String? {
            guard let element = child(name), !element.text.isEmpty,
                  element.children.isEmpty || !element.text.allSatisfy(\.isWhitespace) else { return nil }
            return element.text
        }
        subscript(_ name: String) -> String { value(name) ?? "" }

        static func parse(_ data: Data) throws -> Element {
            let builder = Builder()
            let parser = XMLParser(data: data)
            parser.shouldProcessNamespaces = true
            parser.delegate = builder
            guard parser.parse(), let root = builder.root else {
                throw parser.parserError ?? XerError.notXer
            }
            return root
        }

        final class Builder: NSObject, XMLParserDelegate {
            var root: Element?
            var stack: [Element] = []

            func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                        qualifiedName: String?, attributes: [String: String] = [:]) {
                let element = Element(name: elementName)
                if let parent = stack.last { parent.children.append(element) } else { root = element }
                stack.append(element)
            }

            func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                        qualifiedName: String?) {
                stack.removeLast()
            }

            func parser(_ parser: XMLParser, foundCharacters string: String) {
                stack.last?.text += string
            }
        }
    }

    /// Builds the XER tables from the document.
    struct Converter {
        var writer = XerWriter(version: "XML", exportDate: "")
        var rows: [String: [[String]]] = [:]
        static let fields: [(String, [String])] = [
            ("CALENDAR", ["clndr_id", "clndr_name", "proj_id", "default_flag", "day_hr_cnt", "week_hr_cnt", "clndr_type", "clndr_data", "base_clndr_id"]),
            ("PROJECT", ["proj_id", "proj_short_name", "clndr_id", "critical_path_type", "critical_drtn_hr_cnt",
                         "last_recalc_date", "plan_start_date", "scd_end_date", "plan_end_date", "project_flag",
                         "orig_proj_id", "sum_base_proj_id", "export_flag"]),
            ("SCHEDOPTIONS", ["proj_id", "sched_calendar_on_relationship_lag", "sched_float_type", "sched_outer_depend_type",
                              "sched_open_critical_flag", "sched_retained_logic", "sched_progress_override",
                              "sched_lag_early_start_flag", "sched_use_expect_end_flag"]),
            ("PROJWBS", ["wbs_id", "proj_id", "parent_wbs_id", "wbs_short_name", "wbs_name", "proj_node_flag", "seq_num"]),
            ("ACTVTYPE", ["actv_code_type_id", "actv_code_type", "actv_code_type_scope", "proj_id"]),
            ("ACTVCODE", ["actv_code_id", "actv_code_type_id", "short_name", "actv_code_name", "parent_actv_code_id", "seq_num"]),
            ("ROLES", ["role_id", "role_short_name", "role_name", "parent_role_id"]),
            ("RSRC", ["rsrc_id", "rsrc_short_name", "rsrc_name", "rsrc_type", "clndr_id", "parent_rsrc_id"]),
            ("RSRCCURVDATA", ["curv_id", "curv_name", "default_flag"] + (0...20).map { "pct_usage_\($0)" }),
            ("TASK", ["task_id", "proj_id", "wbs_id", "clndr_id", "task_type", "status_code", "task_code", "task_name",
                      "target_drtn_hr_cnt", "remain_drtn_hr_cnt", "total_float_hr_cnt", "free_float_hr_cnt",
                      "act_start_date", "act_end_date", "early_start_date", "early_end_date", "late_start_date",
                      "late_end_date", "target_start_date", "target_end_date", "restart_date", "reend_date",
                      "cstr_type", "cstr_date", "cstr_type2", "cstr_date2", "driving_path_flag", "phys_complete_pct",
                      "expect_end_date", "suspend_date", "resume_date", "external_early_start_date",
                      "external_late_end_date", "rem_late_start_date", "rem_late_end_date"]),
            ("TASKACTV", ["task_id", "actv_code_type_id", "actv_code_id", "proj_id"]),
            ("TASKPRED", ["task_pred_id", "task_id", "pred_task_id", "proj_id", "pred_proj_id", "pred_type", "lag_hr_cnt"]),
            ("TASKRSRC", ["taskrsrc_id", "task_id", "proj_id", "rsrc_id", "role_id", "curv_id", "target_qty", "act_reg_qty",
                          "act_ot_qty", "remain_qty", "target_cost", "act_reg_cost", "remain_cost", "act_start_date",
                          "act_end_date", "restart_date", "reend_date", "target_start_date", "target_end_date", "cost_per_qty",
                          "rate_type", "cost_per_qty_source_type"]),
            ("UDFTYPE", ["udf_type_id", "table_name", "udf_type_name", "udf_type_label", "logical_data_type"]),
            ("UDFVALUE", ["udf_type_id", "fk_id", "proj_id", "udf_date", "udf_number", "udf_text", "udf_code_id"]),
            ("UDFCODE", ["udf_code_id", "udf_type_id", "short_name", "udf_code_name", "seq_num"]),
            ("ROLERATE", ["role_rate_id", "role_id", "start_date", "max_qty_per_hr"] + Self.priceFields),
            ("RSRCRATE", ["rsrc_rate_id", "rsrc_id", "start_date", "max_qty_per_hr"] + Self.priceFields),
            ("MEMOTYPE", ["memo_type_id", "seq_num", "eps_flag", "proj_flag", "wbs_flag", "task_flag", "memo_type"]),
            ("TASKMEMO", ["memo_id", "task_id", "memo_type_id", "proj_id", "task_memo"]),
            ("WBSMEMO", ["wbs_memo_id", "proj_id", "memo_type_id", "wbs_id", "wbs_memo"]),
            ("COSTTYPE", ["cost_type_id", "seq_num", "cost_type"]),
            ("PROJCOST", ["cost_item_id", "cost_type_id", "proj_id", "task_id", "cost_name", "po_number", "vendor_name",
                          "act_cost", "cost_per_qty", "remain_cost", "target_cost", "target_qty", "qty_name", "cost_descr"]),
            ("TASKPROC", ["proc_id", "task_id", "proj_id", "seq_num", "proc_name", "complete_flag", "proc_wt",
                          "complete_pct", "proc_descr"]),
            ("PROJISSU", ["issue_id", "proj_id", "task_id", "wbs_id", "issue_name", "status_code", "priority_type",
                          "add_date", "add_by_name", "resolv_date", "issue_notes"]),
            ("RISKTYPE", ["risk_type_id", "seq_num", "risk_type", "parent_risk_type_id"]),
            ("PROJRISK", ["risk_id", "proj_id", "risk_code", "risk_name", "status_code", "risk_type_id", "risk_desc",
                          "risk_cause", "risk_effect", "notes", "add_date", "response_type"]),
            ("TASKRISK", ["task_id", "risk_id", "proj_id"]),
            ("DOCCATG", ["doc_catg_id", "seq_num", "doc_catg_name"]),
            ("DOCSTAT", ["doc_status_id", "seq_num", "doc_status_code"]),
            ("DOCUMENT", ["doc_id", "proj_id", "parent_doc_id", "doc_seq_num", "doc_name", "doc_short_name",
                          "version_name", "author_name", "doc_date", "doc_status_id", "doc_catg_id", "deliv_flag",
                          "doc_content", "public_loc", "private_loc"]),
            ("TASKDOC", ["taskdoc_id", "doc_id", "proj_id", "task_id", "wbs_id", "wp_flag"]),
        ]
        static let priceFields = ["cost_per_qty", "cost_per_qty2", "cost_per_qty3", "cost_per_qty4", "cost_per_qty5"]

        init(_ root: Element) {
            var activityProject: [String: String] = [:]
            let projects = root.all("Project").map { ($0, false) } + root.all("BaselineProject").map { ($0, true) }

            for calendar in root.all("Calendar") { addCalendar(calendar, project: nil) }
            for type in root.all("ActivityCodeType") { addCodeType(type, project: nil) }
            for code in root.all("ActivityCode") { addCode(code) }
            for role in root.all("Role") {
                add("ROLES", [role["ObjectId"], role["Id"], role["Name"], role["ParentObjectId"]])
            }
            for resource in root.all("Resource") {
                add("RSRC", [resource["ObjectId"], resource["Id"], resource["Name"],
                             Self.resourceTypes[resource["ResourceType"]] ?? resource["ResourceType"],
                             resource["CalendarObjectId"], resource["ParentObjectId"]])
                addUDFs(resource, owner: resource["ObjectId"], project: "")
            }
            for curve in root.all("ResourceCurve") {
                let values = curve.child("Values")
                add("RSRCCURVDATA", [curve["ObjectId"], curve["Name"], Self.flag(curve.value("IsDefault"))]
                    + (0...20).map { values?.value("Value\($0 * 5)") ?? "0" })
            }
            func prices(_ e: Element) -> [String] { (1...5).map { e[$0 == 1 ? "PricePerUnit" : "PricePerUnit\($0)"] } }
            for rate in root.all("RoleRate") {
                add("ROLERATE", [rate["ObjectId"], rate["RoleObjectId"], Self.date(rate.value("EffectiveDate")),
                                 rate["MaxUnitsPerTime"]] + prices(rate))
            }
            for rate in root.all("ResourceRate") {
                add("RSRCRATE", [rate["ObjectId"], rate["ResourceObjectId"], Self.date(rate.value("EffectiveDate")),
                                 rate["MaxUnitsPerTime"]] + prices(rate))
            }
            for code in root.all("UDFCode") {
                add("UDFCODE", [code["ObjectId"], code["CodeTypeObjectId"], code["CodeValue"], code["Description"],
                                code["SequenceNumber"]])
            }
            for topic in root.all("NotebookTopic") {
                add("MEMOTYPE", [topic["ObjectId"], topic["SequenceNumber"], Self.flag(topic.value("AvailableForEPS")),
                                 Self.flag(topic.value("AvailableForProject")), Self.flag(topic.value("AvailableForWBS")),
                                 Self.flag(topic.value("AvailableForActivity")), topic["Name"]])
            }
            for category in root.all("ExpenseCategory") {
                add("COSTTYPE", [category["ObjectId"], category["SequenceNumber"], category["Name"]])
            }
            for category in root.all("RiskCategory") {
                add("RISKTYPE", [category["ObjectId"], category["SequenceNumber"], category["Name"], category["ParentObjectId"]])
            }
            for category in root.all("DocumentCategory") {
                add("DOCCATG", [category["ObjectId"], category["SequenceNumber"], category["Name"]])
            }
            for status in root.all("DocumentStatusCode") {
                add("DOCSTAT", [status["ObjectId"], status["SequenceNumber"], status["Name"]])
            }
            for type in root.all("UDFType") {
                add("UDFTYPE", [type["ObjectId"], Self.subjectAreas[type["SubjectArea"]] ?? type["SubjectArea"],
                                type["Title"], type["Title"], Self.dataTypes[type["DataType"]] ?? type["DataType"]])
            }

            for (project, isBaseline) in projects {
                let id = project["ObjectId"]
                for activity in project.all("Activity") { activityProject[activity["ObjectId"]] = id }
                let pathType = project.value("CriticalActivityPathType")
                let threshold = project.value("CriticalActivityFloatLimit") ?? project.value("CriticalActivityFloatThreshold")
                    ?? project.child("ScheduleOptions")?.value("CriticalActivityFloatThreshold") ?? "0"
                add("PROJECT", [id, project["Id"], project["ActivityDefaultCalendarObjectId"],
                                pathType == "Longest Path" ? "CT_DrivPath" : "CT_TotFloat", threshold,
                                Self.date(project.value("DataDate")), Self.date(project.value("PlannedStartDate")),
                                Self.date(project.value("ScheduledFinishDate")), Self.date(project.value("MustFinishByDate")),
                                isBaseline ? "N" : "Y", project["OriginalProjectObjectId"],
                                project["CurrentBaselineProjectObjectId"], "Y"])
                // The schedule options' lag calendar wins over the project's own.
                let options = project.child("ScheduleOptions")
                if let lag = options?.value("RelationshipLagCalendar") ?? project.value("RelationshipLagCalendar") {
                    func o(_ name: String) -> String? { options?.value(name) }
                    let outOfSequence = o("OutOfSequenceScheduleType").flatMap { Self.progressedActivities[$0] }
                    add("SCHEDOPTIONS", [id, Self.lagCalendars[lag] ?? lag,
                                         o("ComputeTotalFloatType").map { Self.floatTypes[$0] ?? $0 } ?? "",
                                         o("IgnoreOtherProjectRelationships").map { Self.flag($0) == "Y" ? "SD_None" : "SD_Both" } ?? "",
                                         o("MakeOpenEndedActivitiesCritical").map(Self.flag) ?? "",
                                         outOfSequence.map { $0 == "retained" ? "Y" : "N" } ?? "",
                                         outOfSequence.map { $0 == "progress" ? "Y" : "N" } ?? "",
                                         o("StartToStartLagCalculationType").map(Self.flag) ?? "",
                                         o("UseExpectedFinishDates").map(Self.flag) ?? ""])
                }
                addUDFs(project, owner: id, project: id)
                for calendar in project.all("Calendar") { addCalendar(calendar, project: id) }
                for type in project.all("ActivityCodeType") { addCodeType(type, project: id) }
                for code in project.all("ActivityCode") { addCode(code) }

                // P6 keeps the project's own node at the top of the WBS; XML leaves it out, so it's made here.
                let node = "project-\(id)"
                add("PROJWBS", [node, id, "", project["Id"], project["Name"], "Y", "0"])
                let wbs = project.all("WBS")
                let wbsIDs = Set(wbs.map { $0["ObjectId"] })
                for element in wbs {
                    let parent = element["ParentObjectId"]
                    add("PROJWBS", [element["ObjectId"], id, wbsIDs.contains(parent) ? parent : node, element["Code"],
                                    element["Name"], "N", element["SequenceNumber"]])
                    addUDFs(element, owner: element["ObjectId"], project: id)
                }
                for activity in project.all("Activity") { addActivity(activity, project: id, wbsIDs: wbsIDs, node: node) }
                func wbsOrNode(_ e: Element) -> String {
                    let wbs = e["WBSObjectId"]
                    return wbs.isEmpty || !wbsIDs.contains(wbs) ? node : wbs
                }
                for note in project.all("ProjectNote") {
                    add("WBSMEMO", [note["ObjectId"], id, note["NotebookTopicObjectId"], wbsOrNode(note), note["Note"]])
                }
                for note in project.all("ActivityNote") {
                    add("TASKMEMO", [note["ObjectId"], note["ActivityObjectId"], note["NotebookTopicObjectId"], id, note["Note"]])
                }
                for e in project.all("ActivityExpense") {
                    add("PROJCOST", [e["ObjectId"], e["ExpenseCategoryObjectId"], id, e["ActivityObjectId"], e["ExpenseItem"],
                                     e["DocumentNumber"], e["Vendor"], e["ActualCost"], e["PricePerUnit"], e["RemainingCost"],
                                     e["PlannedCost"], e["PlannedUnits"], e["UnitOfMeasure"], e["ExpenseDescription"]])
                }
                for step in project.all("ActivityStep") {
                    add("TASKPROC", [step["ObjectId"], step["ActivityObjectId"], id, step["SequenceNumber"], step["Name"],
                                     Self.flag(step.value("IsCompleted")), step["Weight"], step["PercentComplete"],
                                     step["Description"]])
                }
                for issue in project.all("ProjectIssue") {
                    add("PROJISSU", [issue["ObjectId"], id, issue["ActivityObjectId"], issue["WBSObjectId"], issue["Name"],
                                     Self.issueStatuses[issue["Status"]] ?? issue["Status"],
                                     Self.priorities[issue["Priority"]] ?? issue["Priority"],
                                     Self.date(issue.value("DateIdentified")), issue["IdentifiedBy"],
                                     Self.date(issue.value("ResolutionDate")), issue["Notes"]])
                }
                for risk in project.all("Risk") {
                    add("PROJRISK", [risk["ObjectId"], id, risk["Id"], risk["Name"],
                                     Self.riskStatuses[risk["Status"]] ?? risk["Status"], risk["RiskCategoryObjectId"],
                                     risk["Description"], risk["Cause"], risk["Effect"], risk["Note"],
                                     Self.date(risk.value("IdentifiedDate")),
                                     risk.value("ResponseType").map { $0.hasPrefix("RP_") ? $0 : "RP_" + $0 } ?? ""])
                }
                for link in project.all("ActivityRisk") {
                    add("TASKRISK", [link["ActivityObjectId"], link["RiskObjectId"], id])
                }
                for document in project.all("Document") {
                    add("DOCUMENT", [document["ObjectId"], id, document["ParentObjectId"], document["SequenceNumber"],
                                     document["Title"], document["ReferenceNumber"], document["Version"], document["Author"],
                                     Self.date(document.value("RevisionDate")), document["DocumentStatusCodeObjectId"],
                                     document["DocumentCategoryObjectId"], Self.flag(document.value("Deliverable")),
                                     document["Description"], document["PublicLocation"], document["PrivateLocation"]])
                }
                for link in project.all("ProjectDocument") {
                    add("TASKDOC", [link["ObjectId"], link["DocumentObjectId"], id, link["ActivityObjectId"],
                                    link["WBSObjectId"], Self.flag(link.value("IsWorkProduct"))])
                }
            }
            // Activities, links and assignments may also sit at the top of the document, with their project named.
            for activity in root.all("Activity") {
                let project = activity["ProjectObjectId"]
                activityProject[activity["ObjectId"]] = project
                addActivity(activity, project: project, wbsIDs: [], node: "project-\(project)")
            }
            let relationships = projects.flatMap { $0.0.all("Relationship") } + root.all("Relationship")
            for relationship in relationships {
                let successor = relationship["SuccessorActivityObjectId"], predecessor = relationship["PredecessorActivityObjectId"]
                let project = relationship.value("SuccessorProjectObjectId") ?? activityProject[successor] ?? ""
                add("TASKPRED", [relationship["ObjectId"], successor, predecessor, project,
                                 relationship.value("PredecessorProjectObjectId") ?? activityProject[predecessor] ?? project,
                                 Self.relationshipTypes[relationship["Type"]] ?? "PR_FS", relationship.value("Lag") ?? "0"])
            }
            let assignments = projects.flatMap { $0.0.all("ResourceAssignment") } + root.all("ResourceAssignment")
            for assignment in assignments {
                let activity = assignment["ActivityObjectId"]
                let actual = assignment.value("ActualUnits") ?? assignment.value("ActualRegularUnits") ?? "0"
                let overtime = assignment.value("ActualUnits") == nil ? assignment.value("ActualOvertimeUnits") ?? "0" : "0"
                let project = assignment.value("ProjectObjectId") ?? activityProject[activity] ?? ""
                add("TASKRSRC", [assignment["ObjectId"], activity, project, assignment["ResourceObjectId"],
                                 assignment["RoleObjectId"], assignment["ResourceCurveObjectId"], assignment["PlannedUnits"],
                                 actual, overtime, assignment["RemainingUnits"], assignment["PlannedCost"],
                                 assignment["ActualCost"], assignment["RemainingCost"],
                                 Self.date(assignment.value("ActualStartDate")), Self.date(assignment.value("ActualFinishDate")),
                                 Self.date(assignment.value("RemainingStartDate")), Self.date(assignment.value("RemainingFinishDate")),
                                 Self.date(assignment.value("PlannedStartDate")), Self.date(assignment.value("PlannedFinishDate")),
                                 assignment["PricePerUnit"], Self.rateTypes[assignment["RateType"]] ?? assignment["RateType"],
                                 Self.rateSources[assignment["RateSource"]] ?? assignment["RateSource"]])
                addUDFs(assignment, owner: assignment["ObjectId"], project: project)
            }

            for (name, fields) in Self.fields where rows[name] != nil {
                writer.setTable(name, fields: fields, rows: rows[name]!)
            }
        }

        mutating func add(_ table: String, _ row: [String]) { rows[table, default: []].append(row) }

        mutating func addActivity(_ activity: Element, project: String, wbsIDs: Set<String>, node: String) {
            let id = activity["ObjectId"]
            let wbs = activity["WBSObjectId"]
            func d(_ name: String) -> String { Self.date(activity.value(name)) }
            add("TASK", [id, project, wbs.isEmpty || (!wbsIDs.isEmpty && !wbsIDs.contains(wbs)) ? node : wbs,
                         activity["CalendarObjectId"], Self.activityTypes[activity["Type"]] ?? "TT_Task",
                         Self.statuses[activity["Status"]] ?? "TK_NotStart", activity["Id"], activity["Name"],
                         activity["PlannedDuration"], activity["RemainingDuration"], activity["TotalFloat"],
                         activity["FreeFloat"], d("ActualStartDate"), d("ActualFinishDate"), d("EarlyStartDate"),
                         d("EarlyFinishDate"), d("LateStartDate"), d("LateFinishDate"), d("PlannedStartDate"),
                         d("PlannedFinishDate"), d("RemainingEarlyStartDate"), d("RemainingEarlyFinishDate"),
                         Self.constraint(activity.value("PrimaryConstraintType")), d("PrimaryConstraintDate"),
                         Self.constraint(activity.value("SecondaryConstraintType")), d("SecondaryConstraintDate"),
                         Self.flag(activity.value("IsLongestPath")), activity["PhysicalPercentComplete"],
                         d("ExpectedFinishDate"), d("SuspendDate"), d("ResumeDate"), d("ExternalEarlyStartDate"),
                         d("ExternalLateFinishDate"), d("RemainingLateStartDate"), d("RemainingLateFinishDate")])
            for code in activity.all("Code") {
                add("TASKACTV", [id, code["TypeObjectId"], code["ValueObjectId"], project])
            }
            addUDFs(activity, owner: id, project: project)
        }

        mutating func addUDFs(_ element: Element, owner: String, project: String) {
            for udf in element.all("UDF") {
                let number = udf.value("DoubleValue") ?? udf.value("CostValue") ?? udf.value("IntegerValue") ?? ""
                let date = Self.date(udf.value("StartDateValue") ?? udf.value("FinishDateValue"))
                let text = udf.value("TextValue") ?? udf.value("IndicatorValue") ?? ""
                add("UDFVALUE", [udf["TypeObjectId"], owner, project, date, number, text, udf["CodeObjectId"]])
            }
        }

        mutating func addCodeType(_ type: Element, project: String?) {
            let scope = Self.scopes[type["Scope"]] ?? (project == nil ? "AS_Global" : "AS_Project")
            add("ACTVTYPE", [type["ObjectId"], type["Name"], scope, type.value("ProjectObjectId") ?? project ?? ""])
        }

        mutating func addCode(_ code: Element) {
            add("ACTVCODE", [code["ObjectId"], code["CodeTypeObjectId"], code["CodeValue"], code["Description"],
                             code["ParentObjectId"], code["SequenceNumber"]])
        }

        mutating func addCalendar(_ calendar: Element, project: String?) {
            add("CALENDAR", [calendar["ObjectId"], calendar["Name"], calendar.value("ProjectObjectId") ?? project ?? "",
                             Self.flag(calendar.value("IsDefault")), calendar["HoursPerDay"], calendar["HoursPerWeek"],
                             Self.calendarTypes[calendar["Type"]] ?? calendar["Type"], Self.definition(calendar),
                             calendar["BaseCalendarObjectId"]])
        }

        /// The calendar written as P6 writes it in an XER file, for `WorkPattern` to read.
        static func definition(_ calendar: Element) -> String {
            func periods(_ element: Element) -> String {
                // Periods that run on from each other are joined, as P6 keeps them.
                var ranges: [Range<Int>] = []
                for time in element.all("WorkTime") {
                    guard let start = time.value("Start").flatMap(Self.time), let finish = time.value("Finish").flatMap(Self.time)
                    else { continue }
                    let range = start..<max(start, min(finish + 1, 1440))
                    if let last = ranges.last, last.upperBound == range.lowerBound {
                        ranges[ranges.count - 1] = last.lowerBound..<range.upperBound
                    } else {
                        ranges.append(range)
                    }
                }
                return ranges.enumerated().map { i, r in
                    "(0||\(i)(s|\(Self.clock(r.lowerBound))|f|\(Self.clock(r.upperBound)))())"
                }.joined()
            }
            let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
            var week = Array(repeating: "", count: 7)
            for hours in calendar.child("StandardWorkWeek")?.all("StandardWorkHours") ?? [] {
                if let i = days.firstIndex(of: hours["DayOfWeek"]) { week[i] = periods(hours) }
            }
            var text = "(0||CalendarData()((0||DaysOfWeek()("
            for (i, day) in week.enumerated() { text += "(0||\(i + 1)()(\(day)))" }
            text += "))(0||Exceptions()("
            for (i, exception) in (calendar.child("HolidayOrExceptions")?.all("HolidayOrException") ?? []).enumerated() {
                guard let date = exception.value("Date").flatMap({ XerDate(Self.date($0)) }) else { continue }
                let times = exception.all("WorkTime")
                // 00:00 to 23:59 is how P6 writes a day off.
                let dayOff = times.isEmpty || (times.count == 1 && times[0].value("Start").flatMap(Self.time) == 0
                    && times[0].value("Finish").flatMap(Self.time) == 1439)
                text += "(0||\(i)(d|\(date.dayNumber + 25_569))(\(dayOff ? "" : periods(exception))))"
            }
            return text + "))))"
        }

        /// "08:00:00" as minutes after midnight.
        static func time(_ text: String) -> Int? {
            let parts = text.split(separator: ":")
            guard parts.count >= 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
            return h * 60 + m
        }

        static func clock(_ minutes: Int) -> String {
            String(format: "%02d:%02d", minutes / 60, minutes % 60)
        }

        /// "2021-11-01T08:00:00" as "2021-11-01 08:00".
        static func date(_ text: String?) -> String {
            guard let text else { return "" }
            let normal = text.replacingOccurrences(of: "T", with: " ")
            return XerDate(normal)?.description ?? ""
        }

        static func flag(_ text: String?) -> String {
            switch text?.lowercased() { case "true", "1", "y", "yes": "Y"; default: "N" }
        }

        static func constraint(_ text: String?) -> String {
            guard let text, !text.isEmpty else { return "" }
            return ConstraintType.labels.first { $0.value.caseInsensitiveCompare(text) == .orderedSame }?.key ?? text
        }

        static let activityTypes = [
            "Task Dependent": "TT_Task", "Resource Dependent": "TT_Rsrc", "Level of Effort": "TT_LOE",
            "Start Milestone": "TT_Mile", "Finish Milestone": "TT_FinMile", "WBS Summary": "TT_WBS",
        ]
        static let statuses = ["Not Started": "TK_NotStart", "In Progress": "TK_Active", "Completed": "TK_Complete"]
        static let relationshipTypes = [
            "Finish to Start": "PR_FS", "Start to Start": "PR_SS", "Finish to Finish": "PR_FF", "Start to Finish": "PR_SF",
        ]
        static let lagCalendars = [
            "Predecessor Activity Calendar": "rcal_Predecessor", "Successor Activity Calendar": "rcal_Successor",
            "24 Hour Calendar": "rcal_24Hour", "Project Default Calendar": "rcal_ProjDefault",
        ]
        static let resourceTypes = ["Labor": "RT_Labor", "Nonlabor": "RT_Equip", "Material": "RT_Mat"]
        static let scopes = ["Global": "AS_Global", "EPS": "AS_EPS", "Project": "AS_Project"]
        static let subjectAreas = [
            "Activity": "TASK", "WBS": "PROJWBS", "Project": "PROJECT", "Resource": "RSRC",
            "Resource Assignment": "TASKRSRC", "Roles": "ROLE",
        ]
        static let calendarTypes = ["Global": "CA_Base", "Project": "CA_Project", "Resource": "CA_Rsrc"]
        static let constraints = [
            "Start On": "CS_MSO", "Start On or Before": "CS_MSOB", "Start On or After": "CS_MSOA", "Finish On": "CS_MEO",
            "Finish On or Before": "CS_MEOB", "Finish On or After": "CS_MEOA", "As Late As Possible": "CS_ALAP",
            "Mandatory Start": "CS_MANDSTART", "Mandatory Finish": "CS_MANDFIN",
        ]
        static let rateTypes = [
            "Price / Unit": "COST_PER_QTY", "Price / Unit 2": "COST_PER_QTY2", "Price / Unit 3": "COST_PER_QTY3",
            "Price / Unit 4": "COST_PER_QTY4", "Price / Unit 5": "COST_PER_QTY5",
        ]
        static let rateSources = ["Resource": "ST_Rsrc", "Role": "ST_Role", "Override": "ST_Custom"]
        static let floatTypes = [
            "Finish Float = Late Finish - Early Finish": "FT_FF", "Start Float = Late Start - Early Start": "FT_SS",
            "Smallest of Start Float and Finish Float": "FT_Min",
        ]
        /// How progressed activities are scheduled, by name in XML, as the writer's keys.
        static let progressedActivities = ["Retained Logic": "retained", "Progress Override": "progress", "Actual Dates": "actual"]
        static let issueStatuses = P6XMLWriter.inverse(RecordLabels.issueStatus)
        static let priorities = P6XMLWriter.inverse(RecordLabels.priority)
        static let riskStatuses = P6XMLWriter.inverse(RecordLabels.riskStatus)
        static let dataTypes = [
            "Text": "FT_TEXT", "Start Date": "FT_START_DATE", "Finish Date": "FT_END_DATE", "Cost": "FT_MONEY",
            "Double": "FT_FLOAT_2_DECIMALS", "Integer": "FT_INT", "Indicator": "FT_STATICTYPE", "Code": "FT_CODE",
        ]
    }
}
