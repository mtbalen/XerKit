import Foundation

extension XerFile {
    /// The export written as P6 XML (`APIBusinessObjects`), for importing into P6 or reading with other tools: the
    /// projects and their baselines, WBS, activities, links, calendars, codes, user-defined fields, resources, roles,
    /// rates, curves and assignments, notebook entries, expenses, steps, issues, risks and documents, as far as
    /// XerKit reads each. Element names and order follow Oracle's schema as MPXJ's generated classes give it; what
    /// has no value is left out. Reading the result back gives the same programme (`XerFile(data:)` reads either).
    public func p6XML() -> Data { P6XMLWriter(self).data() }
}

struct P6XMLWriter {
    let file: XerFile

    init(_ file: XerFile) { self.file = file }

    struct Node {
        var name: String
        var text: String?
        var children: [Node] = []
    }

    // MARK: Writing

    func data() -> Data {
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        out += "<APIBusinessObjects xmlns=\"http://xmlns.oracle.com/Primavera/P6/V25.12/API/BusinessObjects\" "
            + "xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" xsi:schemaLocation=\"\">\n"
        for node in document() { write(node, depth: 1, into: &out) }
        out += "</APIBusinessObjects>\n"
        return Data(out.utf8)
    }

    func write(_ node: Node, depth: Int, into out: inout String) {
        let indent = String(repeating: "  ", count: depth)
        if let text = node.text {
            out += "\(indent)<\(node.name)>\(Self.escape(text))</\(node.name)>\n"
        } else if node.children.isEmpty {
            out += "\(indent)<\(node.name)/>\n"
        } else {
            out += "\(indent)<\(node.name)>\n"
            for child in node.children { write(child, depth: depth + 1, into: &out) }
            out += "\(indent)</\(node.name)>\n"
        }
    }

    /// Text escaped for XML, without the control characters XML 1.0 can't hold.
    static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\t", "\n", "\r": out.unicodeScalars.append(scalar)
            default:
                // XML 1.0 has no place for other control characters or U+FFFE and U+FFFF.
                if scalar.value >= 0x20 && scalar.value != 0xFFFE && scalar.value != 0xFFFF { out.unicodeScalars.append(scalar) }
            }
        }
        return out
    }

    /// An element with its simple fields first, in the schema's order (by name, in ASCII order), any without a
    /// value left out, then its child elements.
    static func element(_ name: String, _ fields: [String: String?], _ children: [Node] = []) -> Node {
        let scalars = fields.compactMap { key, value -> Node? in
            guard let value, !value.isEmpty else { return nil }
            return Node(name: key, text: value)
        }.sorted { $0.name.utf8.lexicographicallyPrecedes($1.name.utf8) }
        return Node(name: name, children: scalars + children)
    }

    // MARK: Values

    static func date(_ row: XerRow, _ field: String) -> String? {
        row.date(field).map { "\($0.description.replacingOccurrences(of: " ", with: "T")):00" }
    }

    static func flag(_ row: XerRow, _ field: String) -> String? {
        row.value(field).map { $0 == "Y" ? "true" : "false" }
    }

    static func sum(_ row: XerRow, _ fields: String...) -> String? {
        let values = fields.compactMap { row.number($0) }
        return values.isEmpty ? nil : number(values.reduce(0, +))
    }

    static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
    }

    static func inverse(_ map: [String: String]) -> [String: String] {
        Dictionary(map.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
    }

    typealias C = P6XML.Converter
    static let activityTypes = inverse(C.activityTypes)
    static let statuses = inverse(C.statuses)
    static let relationshipTypes = inverse(C.relationshipTypes)
    static let lagCalendars = inverse(C.lagCalendars)
    static let resourceTypes = inverse(C.resourceTypes)
    static let scopes = inverse(C.scopes)
    static let subjectAreas = inverse(C.subjectAreas)
    static let dataTypes = inverse(C.dataTypes).merging(["FT_FLOAT": "Double"]) { first, _ in first }
    static let calendarTypes = inverse(C.calendarTypes)
    static let constraints = inverse(C.constraints)
    static let rateTypes = inverse(C.rateTypes)
    static let rateSources = inverse(C.rateSources)
    static let floatTypes = inverse(C.floatTypes)
    static let progressedActivities = inverse(C.progressedActivities)
    static let issueStatuses = RecordLabels.issueStatus
    static let priorities = RecordLabels.priority
    static let riskStatuses = RecordLabels.riskStatus

    // MARK: The document

    func document() -> [Node] {
        typealias W = P6XMLWriter
        func rows(_ table: String) -> [XerRow] { Array(file.rows(table)) }
        func grouped(_ table: String, by field: String) -> [String: [XerRow]] {
            Dictionary(grouping: rows(table)) { $0[field] ?? "" }
        }

        // User-defined field values, by the table they're on and the row they belong to.
        let udfTypes = Dictionary(rows("UDFTYPE").compactMap { r in r.value("udf_type_id").map { ($0, r) } },
                                  uniquingKeysWith: { first, _ in first })
        var udfs: [String: [String: [Node]]] = [:]
        for r in rows("UDFVALUE") {
            guard let typeID = r.value("udf_type_id"), let owner = r.value("fk_id") else { continue }
            let type = udfTypes[typeID]
            let table = type?.value("table_name") ?? ""
            var children = [Node(name: "TypeObjectId", text: typeID)]
            func add(_ name: String, _ value: String?) {
                if let value, !value.isEmpty { children.append(Node(name: name, text: value)) }
            }
            switch type?.value("logical_data_type") ?? "" {
            case _ where r.value("udf_code_id") != nil: add("CodeObjectId", r.value("udf_code_id"))
            case "FT_MONEY": add("CostValue", r.value("udf_number"))
            case "FT_INT": add("IntegerValue", r.value("udf_number"))
            case "FT_STATICTYPE": add("IndicatorValue", r.value("udf_text"))
            case "FT_FLOAT_2_DECIMALS", "FT_FLOAT": add("DoubleValue", r.value("udf_number"))
            case "FT_START_DATE": add("StartDateValue", W.date(r, "udf_date"))
            case "FT_END_DATE": add("FinishDateValue", W.date(r, "udf_date"))
            default:
                add("TextValue", r.value("udf_text"))
                if r.value("udf_text") == nil { add("DoubleValue", r.value("udf_number")) }
            }
            guard children.count > 1 else { continue }
            udfs[table, default: [:]][owner, default: []].append(Node(name: "UDF", children: children))
        }
        func udf(_ table: String, _ id: String?) -> [Node] { id.flatMap { udfs[table]?[$0] } ?? [] }

        var out: [Node] = []
        for r in rows("UDFTYPE") {
            out.append(W.element("UDFType", [
                "DataType": r.value("logical_data_type").map { W.dataTypes[$0] ?? $0 },
                "ObjectId": r.value("udf_type_id"),
                "SubjectArea": r.value("table_name").map { W.subjectAreas[$0] ?? $0 },
                "Title": r.value("udf_type_label") ?? r.value("udf_type_name"),
            ]))
        }
        for r in rows("UDFCODE") {
            out.append(W.element("UDFCode", [
                "CodeTypeObjectId": r.value("udf_type_id"), "CodeValue": r.value("short_name"),
                "Description": r.value("udf_code_name"), "ObjectId": r.value("udf_code_id"),
                "SequenceNumber": r.value("seq_num"),
            ]))
        }
        for r in rows("COSTTYPE") {
            out.append(W.element("ExpenseCategory", [
                "Name": r.value("cost_type"), "ObjectId": r.value("cost_type_id"), "SequenceNumber": r.value("seq_num"),
            ]))
        }
        for r in rows("MEMOTYPE") {
            out.append(W.element("NotebookTopic", [
                "AvailableForActivity": W.flag(r, "task_flag"), "AvailableForEPS": W.flag(r, "eps_flag"),
                "AvailableForProject": W.flag(r, "proj_flag"), "AvailableForWBS": W.flag(r, "wbs_flag"),
                "Name": r.value("memo_type"), "ObjectId": r.value("memo_type_id"), "SequenceNumber": r.value("seq_num"),
            ]))
        }
        let calendars = grouped("CALENDAR", by: "proj_id")
        out += (calendars[""] ?? []).map(calendar)
        for r in rows("RSRCCURVDATA") {
            let values = (0...20).map { Node(name: "Value\($0 * 5)", text: r.value("pct_usage_\($0)") ?? "0") }
            out.append(W.element("ResourceCurve", [
                "IsDefault": W.flag(r, "default_flag"), "Name": r.value("curv_name"), "ObjectId": r.value("curv_id"),
            ], [Node(name: "Values", children: values)]))
        }
        func prices(_ r: XerRow) -> [String: String?] {
            ["PricePerUnit": r.value("cost_per_qty"), "PricePerUnit2": r.value("cost_per_qty2"),
             "PricePerUnit3": r.value("cost_per_qty3"), "PricePerUnit4": r.value("cost_per_qty4"),
             "PricePerUnit5": r.value("cost_per_qty5"), "MaxUnitsPerTime": r.value("max_qty_per_hr")]
        }
        for r in rows("ROLES") {
            out.append(W.element("Role", [
                "Id": r.value("role_short_name"), "Name": r.value("role_name"), "ObjectId": r.value("role_id"),
                "ParentObjectId": r.value("parent_role_id"),
            ]))
        }
        for r in rows("ROLERATE") {
            out.append(W.element("RoleRate", prices(r).merging([
                "EffectiveDate": W.date(r, "start_date"), "ObjectId": r.value("role_rate_id"), "RoleObjectId": r.value("role_id"),
            ]) { first, _ in first }))
        }
        for r in rows("RSRC") {
            out.append(W.element("Resource", [
                "CalendarObjectId": r.value("clndr_id"), "Id": r.value("rsrc_short_name"), "Name": r.value("rsrc_name"),
                "ObjectId": r.value("rsrc_id"), "ParentObjectId": r.value("parent_rsrc_id"),
                "ResourceType": r.value("rsrc_type").map { W.resourceTypes[$0] ?? $0 },
            ], udf("RSRC", r.value("rsrc_id"))))
        }
        for r in rows("RSRCRATE") {
            out.append(W.element("ResourceRate", prices(r).merging([
                "EffectiveDate": W.date(r, "start_date"), "ObjectId": r.value("rsrc_rate_id"),
                "ResourceObjectId": r.value("rsrc_id"),
            ]) { first, _ in first }))
        }
        let codeTypes = rows("ACTVTYPE")
        let codesByType = grouped("ACTVCODE", by: "actv_code_type_id")
        func codeType(_ r: XerRow) -> Node {
            W.element("ActivityCodeType", [
                "Name": r.value("actv_code_type"), "ObjectId": r.value("actv_code_type_id"),
                "ProjectObjectId": r.value("actv_code_type_scope") == "AS_Project" ? r.value("proj_id") : nil,
                "Scope": r.value("actv_code_type_scope").map { W.scopes[$0] ?? $0 }, "SequenceNumber": r.value("seq_num"),
            ])
        }
        func codes(of type: XerRow) -> [Node] {
            (codesByType[type["actv_code_type_id"] ?? ""] ?? []).map { r in
                W.element("ActivityCode", [
                    "CodeTypeObjectId": r.value("actv_code_type_id"), "CodeValue": r.value("short_name"),
                    "Description": r.value("actv_code_name"), "ObjectId": r.value("actv_code_id"),
                    "ParentObjectId": r.value("parent_actv_code_id"), "SequenceNumber": r.value("seq_num"),
                ])
            }
        }
        let sharedTypes = codeTypes.filter { $0.value("actv_code_type_scope") != "AS_Project" }
        out += sharedTypes.map(codeType)
        out += sharedTypes.flatMap(codes)
        for r in rows("DOCCATG") {
            out.append(W.element("DocumentCategory", [
                "Name": r.value("doc_catg_name"), "ObjectId": r.value("doc_catg_id"), "SequenceNumber": r.value("seq_num"),
            ]))
        }
        for r in rows("DOCSTAT") {
            out.append(W.element("DocumentStatusCode", [
                "Name": r.value("doc_status_code"), "ObjectId": r.value("doc_status_id"), "SequenceNumber": r.value("seq_num"),
            ]))
        }
        for r in rows("RISKTYPE") {
            out.append(W.element("RiskCategory", [
                "Name": r.value("risk_type"), "ObjectId": r.value("risk_type_id"),
                "ParentObjectId": r.value("parent_risk_type_id"), "SequenceNumber": r.value("seq_num"),
            ]))
        }

        // Each project, with what belongs to it.
        let wbs = grouped("PROJWBS", by: "proj_id")
        let tasks = grouped("TASK", by: "proj_id")
        let taskCodes = grouped("TASKACTV", by: "task_id")
        let links = grouped("TASKPRED", by: "proj_id")
        let assignments = grouped("TASKRSRC", by: "proj_id")
        let expenses = grouped("PROJCOST", by: "proj_id")
        let notes = grouped("TASKMEMO", by: "proj_id")
        let wbsNotes = grouped("WBSMEMO", by: "proj_id")
        let steps = grouped("TASKPROC", by: "proj_id")
        let issues = grouped("PROJISSU", by: "proj_id")
        let documents = grouped("DOCUMENT", by: "proj_id")
        let documentLinks = grouped("TASKDOC", by: "proj_id")
        let options = grouped("SCHEDOPTIONS", by: "proj_id")
        let risks = Dictionary(grouping: rows("PRORISK") + rows("PROJRISK")) { $0["proj_id"] ?? "" }
        let riskLinks = grouped("TASKRISK", by: "proj_id")
        var projects: [Node] = [], baselines: [Node] = []
        for p in rows("PROJECT") where p.value("export_flag") != "N" {
            let id = p["proj_id"] ?? ""
            let isBaseline = p.value("project_flag") == "N"
            let nodes = wbs[id] ?? []
            let root = nodes.first { $0.flag("proj_node_flag") }
            let rootID = root?.value("wbs_id")
            let option = options[id]?.first
            var children = udf("PROJECT", id) + (calendars[id] ?? []).map(calendar)
            for r in nodes where !r.flag("proj_node_flag") {
                let parent = r.value("parent_wbs_id")
                children.append(W.element("WBS", [
                    "Code": r.value("wbs_short_name"), "Name": r.value("wbs_name"), "ObjectId": r.value("wbs_id"),
                    "ParentObjectId": parent == rootID ? nil : parent, "ProjectObjectId": id, "SequenceNumber": r.value("seq_num"),
                ], udf("PROJWBS", r.value("wbs_id"))))
            }
            for r in wbsNotes[id] ?? [] {
                let node = r.value("wbs_id")
                children.append(W.element("ProjectNote", [
                    "Note": r["wbs_memo"], "NotebookTopicObjectId": r.value("memo_type_id"), "ObjectId": r.value("wbs_memo_id"),
                    "ProjectObjectId": id, "WBSObjectId": node == rootID ? nil : node,
                ]))
            }
            let ownTypes = codeTypes.filter { $0.value("actv_code_type_scope") == "AS_Project" && $0.value("proj_id") == id }
            children += ownTypes.map(codeType)
            children += ownTypes.flatMap(codes)
            for r in tasks[id] ?? [] {
                let taskID = r.value("task_id")
                let codeNodes = (taskCodes[taskID ?? ""] ?? []).map { c in
                    Node(name: "Code", children: [Node(name: "TypeObjectId", text: c["actv_code_type_id"] ?? ""),
                                                  Node(name: "ValueObjectId", text: c["actv_code_id"] ?? "")])
                }
                children.append(W.element("Activity", [
                    "ActualFinishDate": W.date(r, "act_end_date"), "ActualStartDate": W.date(r, "act_start_date"),
                    "CalendarObjectId": r.value("clndr_id"), "EarlyFinishDate": W.date(r, "early_end_date"),
                    "EarlyStartDate": W.date(r, "early_start_date"), "ExpectedFinishDate": W.date(r, "expect_end_date"),
                    "ExternalEarlyStartDate": W.date(r, "external_early_start_date"),
                    "ExternalLateFinishDate": W.date(r, "external_late_end_date"),
                    "FreeFloat": r.value("free_float_hr_cnt"), "Id": r.value("task_code"),
                    "IsLongestPath": W.flag(r, "driving_path_flag"), "LateFinishDate": W.date(r, "late_end_date"),
                    "LateStartDate": W.date(r, "late_start_date"), "Name": r["task_name"],
                    "ObjectId": taskID, "PhysicalPercentComplete": r.value("phys_complete_pct"),
                    "PlannedDuration": r.value("target_drtn_hr_cnt"), "PlannedFinishDate": W.date(r, "target_end_date"),
                    "PlannedStartDate": W.date(r, "target_start_date"), "PrimaryConstraintDate": W.date(r, "cstr_date"),
                    "PrimaryConstraintType": r.value("cstr_type").map { W.constraints[$0] ?? $0 },
                    "ProjectObjectId": id, "RemainingDuration": r.value("remain_drtn_hr_cnt"),
                    "RemainingEarlyFinishDate": W.date(r, "reend_date"), "RemainingEarlyStartDate": W.date(r, "restart_date"),
                    "RemainingLateFinishDate": W.date(r, "rem_late_end_date"),
                    "RemainingLateStartDate": W.date(r, "rem_late_start_date"), "ResumeDate": W.date(r, "resume_date"),
                    "SecondaryConstraintDate": W.date(r, "cstr_date2"),
                    "SecondaryConstraintType": r.value("cstr_type2").map { W.constraints[$0] ?? $0 },
                    "Status": r.value("status_code").map { W.statuses[$0] ?? $0 }, "SuspendDate": W.date(r, "suspend_date"),
                    "TotalFloat": r.value("total_float_hr_cnt"), "Type": r.value("task_type").map { W.activityTypes[$0] ?? $0 },
                    "WBSObjectId": r.value("wbs_id") == rootID ? nil : r.value("wbs_id"),
                ], codeNodes + udf("TASK", taskID)))
            }
            for r in assignments[id] ?? [] {
                children.append(W.element("ResourceAssignment", [
                    "ActivityObjectId": r.value("task_id"), "ActualCost": W.sum(r, "act_reg_cost", "act_ot_cost"),
                    "ActualFinishDate": W.date(r, "act_end_date"), "ActualStartDate": W.date(r, "act_start_date"),
                    "ActualUnits": W.sum(r, "act_reg_qty", "act_ot_qty"), "ObjectId": r.value("taskrsrc_id"),
                    "PlannedCost": r.value("target_cost"), "PlannedFinishDate": W.date(r, "target_end_date"),
                    "PlannedStartDate": W.date(r, "target_start_date"), "PlannedUnits": r.value("target_qty"),
                    "PricePerUnit": r.value("cost_per_qty"), "ProjectObjectId": id,
                    "RateSource": r.value("cost_per_qty_source_type").map { W.rateSources[$0] ?? $0 },
                    "RateType": r.value("rate_type").map { W.rateTypes[$0] ?? $0 }, "RemainingCost": r.value("remain_cost"),
                    "RemainingFinishDate": W.date(r, "reend_date"), "RemainingStartDate": W.date(r, "restart_date"),
                    "RemainingUnits": r.value("remain_qty"), "ResourceCurveObjectId": r.value("curv_id"),
                    "ResourceObjectId": r.value("rsrc_id"), "RoleObjectId": r.value("role_id"),
                ], udf("TASKRSRC", r.value("taskrsrc_id"))))
            }
            for r in expenses[id] ?? [] {
                children.append(W.element("ActivityExpense", [
                    "ActivityObjectId": r.value("task_id"), "ActualCost": r.value("act_cost"),
                    "DocumentNumber": r.value("po_number"), "ExpenseCategoryObjectId": r.value("cost_type_id"),
                    "ExpenseDescription": r.value("cost_descr"), "ExpenseItem": r.value("cost_name"),
                    "ObjectId": r.value("cost_item_id"), "PlannedCost": r.value("target_cost"),
                    "PlannedUnits": r.value("target_qty"), "PricePerUnit": r.value("cost_per_qty"), "ProjectObjectId": id,
                    "RemainingCost": r.value("remain_cost"), "UnitOfMeasure": r.value("qty_name"), "Vendor": r.value("vendor_name"),
                ]))
            }
            for r in notes[id] ?? [] {
                children.append(W.element("ActivityNote", [
                    "ActivityObjectId": r.value("task_id"), "Note": r["task_memo"],
                    "NotebookTopicObjectId": r.value("memo_type_id"), "ObjectId": r.value("memo_id"), "ProjectObjectId": id,
                ]))
            }
            for r in steps[id] ?? [] {
                children.append(W.element("ActivityStep", [
                    "ActivityObjectId": r.value("task_id"), "Description": r.value("proc_descr"),
                    "IsCompleted": W.flag(r, "complete_flag"), "Name": r.value("proc_name"), "ObjectId": r.value("proc_id"),
                    "PercentComplete": r.value("complete_pct"), "ProjectObjectId": id, "SequenceNumber": r.value("seq_num"),
                    "Weight": r.value("proc_wt"),
                ]))
            }
            for r in links[id] ?? [] {
                children.append(W.element("Relationship", [
                    "Lag": r.value("lag_hr_cnt"), "ObjectId": r.value("task_pred_id"),
                    "PredecessorActivityObjectId": r.value("pred_task_id"), "PredecessorProjectObjectId": r.value("pred_proj_id"),
                    "SuccessorActivityObjectId": r.value("task_id"), "SuccessorProjectObjectId": id,
                    "Type": r.value("pred_type").map { W.relationshipTypes[$0] ?? $0 },
                ]))
            }
            for r in issues[id] ?? [] {
                children.append(W.element("ProjectIssue", [
                    "ActivityObjectId": r.value("task_id"), "DateIdentified": W.date(r, "add_date"),
                    "IdentifiedBy": r.value("add_by_name"), "Name": r.value("issue_name"), "Notes": r.value("issue_notes"),
                    "ObjectId": r.value("issue_id"), "Priority": r.value("priority_type").map { W.priorities[$0] ?? $0 },
                    "ProjectObjectId": id, "ResolutionDate": W.date(r, "resolv_date"),
                    "Status": r.value("status_code").map { W.issueStatuses[$0] ?? $0 }, "WBSObjectId": r.value("wbs_id"),
                ]))
            }
            for r in documents[id] ?? [] {
                children.append(W.element("Document", [
                    "Author": r.value("author_name"), "Deliverable": W.flag(r, "deliv_flag"), "Description": r.value("doc_content"),
                    "DocumentCategoryObjectId": r.value("doc_catg_id"), "DocumentStatusCodeObjectId": r.value("doc_status_id"),
                    "ObjectId": r.value("doc_id"), "ParentObjectId": r.value("parent_doc_id"),
                    "PrivateLocation": r.value("private_loc"), "ProjectObjectId": id, "PublicLocation": r.value("public_loc"),
                    "ReferenceNumber": r.value("doc_short_name"), "RevisionDate": W.date(r, "doc_date"),
                    "SequenceNumber": r.value("doc_seq_num"), "Title": r.value("doc_name"), "Version": r.value("version_name"),
                ]))
            }
            for r in documentLinks[id] ?? [] {
                children.append(W.element("ProjectDocument", [
                    "ActivityObjectId": r.value("task_id"), "DocumentObjectId": r.value("doc_id"),
                    "IsWorkProduct": W.flag(r, "wp_flag"), "ObjectId": r.value("taskdoc_id"), "ProjectObjectId": id,
                    "WBSObjectId": r.value("wbs_id"),
                ]))
            }
            if let o = option {
                children.append(W.element("ScheduleOptions", [
                    "ComputeTotalFloatType": o.value("sched_float_type").map { W.floatTypes[$0] ?? $0 },
                    "IgnoreOtherProjectRelationships": o.value("sched_outer_depend_type").map { $0 == "SD_None" ? "true" : "false" },
                    "MakeOpenEndedActivitiesCritical": W.flag(o, "sched_open_critical_flag"),
                    "OutOfSequenceScheduleType": o.flag("sched_progress_override") ? W.progressedActivities["progress"]
                        : o.value("sched_retained_logic") == "N" ? W.progressedActivities["actual"]
                        : W.progressedActivities["retained"],
                    "ProjectObjectId": id,
                    "RelationshipLagCalendar": o.value("sched_calendar_on_relationship_lag").map { W.lagCalendars[$0] ?? $0 },
                    "StartToStartLagCalculationType": W.flag(o, "sched_lag_early_start_flag"),
                    "UseExpectedFinishDates": W.flag(o, "sched_use_expect_end_flag"),
                ]))
            }
            for r in risks[id] ?? [] {
                children.append(W.element("Risk", [
                    "Cause": r.value("risk_cause"), "Description": r.value("risk_desc"), "Effect": r.value("risk_effect"),
                    "Id": r.value("risk_code"), "IdentifiedDate": W.date(r, "add_date"), "Name": r.value("risk_name"),
                    "Note": r.value("notes"), "ObjectId": r.value("risk_id"), "ProjectObjectId": id,
                    // P6's response codes, RP_Reduce and so on, by their names.
                    "ResponseType": r.value("response_type").map { $0.hasPrefix("RP_") ? String($0.dropFirst(3)) : $0 },
                    "RiskCategoryObjectId": r.value("risk_type_id"),
                    "Status": r.value("status_code").map { W.riskStatuses[$0] ?? $0 },
                ]))
            }
            for r in riskLinks[id] ?? [] {
                children.append(W.element("ActivityRisk", [
                    "ActivityObjectId": r.value("task_id"), "ProjectObjectId": id, "RiskObjectId": r.value("risk_id"),
                ]))
            }
            let node = W.element(isBaseline ? "BaselineProject" : "Project", [
                "ActivityDefaultCalendarObjectId": p.value("clndr_id"),
                "CriticalActivityFloatLimit": p.value("critical_drtn_hr_cnt"),
                "CriticalActivityPathType": p.value("critical_path_type") == "CT_DrivPath" ? "Longest Path" : "Critical Float",
                "CurrentBaselineProjectObjectId": isBaseline ? nil : p.value("sum_base_proj_id"),
                "DataDate": W.date(p, "last_recalc_date"), "Id": p.value("proj_short_name"),
                "MustFinishByDate": W.date(p, "plan_end_date"), "Name": root?.value("wbs_name") ?? p.value("proj_short_name"),
                "ObjectId": id, "OriginalProjectObjectId": isBaseline ? p.value("orig_proj_id") : nil,
                "PlannedStartDate": W.date(p, "plan_start_date"),
                "RelationshipLagCalendar": isBaseline ? nil
                    : option?.value("sched_calendar_on_relationship_lag").map { W.lagCalendars[$0] ?? $0 },
                "ScheduledFinishDate": W.date(p, "scd_end_date"),
            ], children)
            if isBaseline { baselines.append(node) } else { projects.append(node) }
        }
        return out + projects + baselines
    }

    /// A calendar with its working week and exceptions, read from P6's definition; a work time's finish is its last
    /// working minute, and a day off is an exception with no work times.
    func calendar(_ r: XerRow) -> Node {
        typealias W = P6XMLWriter
        var children: [Node] = []
        if let pattern = r["clndr_data"].flatMap(WorkPattern.init(p6:)) {
            func times(_ periods: [Range<Int>]) -> [Node] {
                // A whole working day goes in two halves, since 00:00 to 23:59 alone reads as a day off.
                let periods = periods == [0..<1440] ? [0..<720, 720..<1440] : periods
                return periods.map { p in
                    Node(name: "WorkTime", children: [Node(name: "Start", text: Self.clock(p.lowerBound)),
                                                      Node(name: "Finish", text: Self.clock(p.upperBound - 1))])
                }
            }
            let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
            children.append(Node(name: "StandardWorkWeek", children: days.enumerated().map { i, day in
                Node(name: "StandardWorkHours", children: [Node(name: "DayOfWeek", text: day)] + times(pattern.week[i]))
            }))
            children.append(Node(name: "HolidayOrExceptions", children: pattern.exceptions.keys.sorted().map { day in
                let date = XerDate(minutes: day * 1440).description.prefix(10)
                return Node(name: "HolidayOrException", children: [Node(name: "Date", text: "\(date)T00:00:00")]
                    + times(pattern.exceptions[day]!))
            }))
        }
        return W.element("Calendar", [
            "BaseCalendarObjectId": r.value("base_clndr_id"), "HoursPerDay": r.value("day_hr_cnt"), "HoursPerWeek": r.value("week_hr_cnt"),
            "IsDefault": W.flag(r, "default_flag"), "Name": r.value("clndr_name"), "ObjectId": r.value("clndr_id"),
            "ProjectObjectId": r.value("proj_id"), "Type": r.value("clndr_type").map { W.calendarTypes[$0] ?? $0 },
        ], children)
    }

    /// Minutes after midnight as "08:00:00".
    static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d:00", minutes / 60, minutes % 60) }
}
