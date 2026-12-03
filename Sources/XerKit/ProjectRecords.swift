import Foundation

/// A notebook entry on an activity or WBS node: P6 keeps it as HTML under a topic ("Delay notes", say).
public struct Note: Sendable, Hashable, Codable {
    public let topic: String
    public let html: String

    public init(topic: String, html: String) {
        self.topic = topic
        self.html = html
    }

    /// The note as plain text: tags taken out, paragraphs and line breaks kept as new lines.
    public var text: String { HTMLText.plain(html) }
}

/// An expense on an activity: a cost that isn't a resource's, such as a subcontract or materials bought in.
public struct Expense: Sendable, Hashable, Codable {
    public let id: String
    /// The expense item's name: what expenses are matched by between programmes.
    public let name: String
    public let category: String?
    public let budgetedCost: Double
    public let actualCost: Double
    public let remainingCost: Double
    public let budgetedUnits: Double?
    public let unitName: String?
    public let pricePerUnit: Double?
    public let vendor: String?
    public let description: String?

    public init(id: String, name: String, category: String? = nil, budgetedCost: Double = 0, actualCost: Double = 0,
                remainingCost: Double = 0, budgetedUnits: Double? = nil, unitName: String? = nil,
                pricePerUnit: Double? = nil, vendor: String? = nil, description: String? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.budgetedCost = budgetedCost
        self.actualCost = actualCost
        self.remainingCost = remainingCost
        self.budgetedUnits = budgetedUnits
        self.unitName = unitName
        self.pricePerUnit = pricePerUnit
        self.vendor = vendor
        self.description = description
    }

    /// Actual plus remaining: what it's now expected to cost.
    public var costAtCompletion: Double { actualCost + remainingCost }
}

/// A step: a named part of an activity's work, with a weight and how far it has got.
public struct Step: Sendable, Hashable, Codable {
    public let id: String
    /// The step's name: what steps are matched by between programmes.
    public let name: String
    public let sequence: Int
    public let weight: Double?
    public let percentComplete: Double?
    public let isComplete: Bool
    public let description: String?

    public init(id: String, name: String, sequence: Int = 0, weight: Double? = nil, percentComplete: Double? = nil,
                isComplete: Bool = false, description: String? = nil) {
        self.id = id
        self.name = name
        self.sequence = sequence
        self.weight = weight
        self.percentComplete = percentComplete
        self.isComplete = isComplete
        self.description = description
    }
}

/// Something a project keeps alongside its activities: an issue, a risk, a document or work product, or a WBS
/// node's notebook entry.
public struct ProjectRecord: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable, CaseIterable {
        case issue, risk, document, wbsNote

        public var label: String {
            switch self {
            case .issue: "Issue"
            case .risk: "Risk"
            case .document: "Document"
            case .wbsNote: "WBS note"
            }
        }
    }

    public let kind: Kind
    public let id: String
    /// What it's matched by between programmes: a risk's ID, a document's reference, a WBS note's WBS and topic;
    /// otherwise its name.
    public let key: String
    public let name: String
    public let status: String?
    /// Its notes, description or note text, as plain text.
    public let text: String?
    /// Everything else it records that's compared: priority, dates, category, version, author and so on.
    public let details: [String: String]
    /// The activities it's attached to, by internal id.
    public let activityIDs: [String]

    public init(kind: Kind, id: String, key: String? = nil, name: String, status: String? = nil, text: String? = nil,
                details: [String: String] = [:], activityIDs: [String] = []) {
        self.kind = kind
        self.id = id
        self.key = key ?? name
        self.name = name
        self.status = status
        self.text = text
        self.details = details
        self.activityIDs = activityIDs
    }
}

extension Project {
    public var issues: [ProjectRecord] { records.filter { $0.kind == .issue } }
    public var risks: [ProjectRecord] { records.filter { $0.kind == .risk } }
    public var documents: [ProjectRecord] { records.filter { $0.kind == .document } }
    /// WBS nodes' notebook entries, keyed by the node's WBS path and the topic.
    public var wbsNotes: [ProjectRecord] { records.filter { $0.kind == .wbsNote } }
}

/// P6's labels for the codes its issue tables use; codes this doesn't know are shown as they are.
enum RecordLabels {
    static let issueStatus = ["ISS_Open": "Open", "ISS_Closed": "Closed", "ISS_OnHold": "On Hold"]
    static let priority = ["PT_Top": "Top", "PT_High": "High", "PT_Normal": "Normal", "PT_Low": "Low", "PT_Lowest": "Lowest"]
    static let riskStatus = ["RS_Proposed": "Proposed", "RS_Open": "Open", "RS_Active": "Active", "RS_Rejected": "Rejected",
                             "RS_Managed": "Managed", "RS_Impacted": "Impacted"]
}

/// Notebook HTML as plain text.
enum HTMLText {
    static func plain(_ html: String) -> String {
        guard html.contains("<") || html.contains("&") else { return html.trimmingCharacters(in: .whitespacesAndNewlines) }
        var text = ""
        var i = html.startIndex
        while i < html.endIndex {
            let c = html[i]
            if c == "<", let close = html[i...].firstIndex(of: ">") {
                let tag = html[html.index(after: i)..<close].lowercased()
                let name = tag.drop { $0 == "/" }.prefix { $0.isLetter || $0.isNumber }
                if ["br", "p", "div", "li", "tr", "h1", "h2", "h3", "h4", "h5", "h6"].contains(String(name)) { text += "\n" }
                if tag.hasPrefix("style") || tag.hasPrefix("script"),
                   let end = html.range(of: "</\(name)>", options: .caseInsensitive, range: close..<html.endIndex) {
                    i = end.upperBound
                    continue
                }
                i = html.index(after: close)
            } else if c == "&", let semi = html[i...].prefix(10).firstIndex(of: ";") {
                let entity = String(html[html.index(after: i)..<semi])
                text += decode(entity) ?? String(html[i...semi])
                i = html.index(after: semi)
            } else {
                text.append(c)
                i = html.index(after: i)
            }
        }
        // Lines trimmed, runs of blank lines and spaces closed up.
        let lines = text.replacingOccurrences(of: "\r", with: "").split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\u{A0}" }).joined(separator: " ") }
        var out: [String] = []
        for line in lines where !(line.isEmpty && (out.last?.isEmpty ?? true)) { out.append(line) }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decode(_ entity: String) -> String? {
        switch entity {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return " "
        default:
            let number = entity.hasPrefix("#x") || entity.hasPrefix("#X") ? UInt32(entity.dropFirst(2), radix: 16)
                : entity.hasPrefix("#") ? UInt32(entity.dropFirst()) : nil
            return number.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
        }
    }
}

/// The notebook, expense, step, issue, risk and document tables of an export, read once.
struct RecordTables {
    var notes: [String: [Note]] = [:]
    var expenses: [String: [Expense]] = [:]
    var steps: [String: [Step]] = [:]
    var byProject: [String: [ProjectRecord]] = [:]
    /// WBS notes by project, still to be keyed by their WBS path: (WBS id, topic, record).
    var wbsNotes: [String: [(wbs: String, record: ProjectRecord)]] = [:]

    init(_ file: XerFile) {
        func names(_ table: String, _ id: String, _ name: String) -> [String: String] {
            Dictionary(file.rows(table).compactMap { row in row.value(id).map { ($0, row.value(name) ?? $0) } },
                       uniquingKeysWith: { first, _ in first })
        }
        let topics = names("MEMOTYPE", "memo_type_id", "memo_type")
        for row in file.rows("TASKMEMO") {
            guard let task = row.value("task_id") else { continue }
            let topic = row.value("memo_type_id").map { topics[$0] ?? $0 } ?? ""
            notes[task, default: []].append(Note(topic: topic, html: row["task_memo"] ?? ""))
        }
        for row in file.rows("WBSMEMO") {
            guard let wbs = row.value("wbs_id") else { continue }
            let topic = row.value("memo_type_id").map { topics[$0] ?? $0 } ?? ""
            let note = Note(topic: topic, html: row["wbs_memo"] ?? "")
            wbsNotes[row.value("proj_id") ?? "", default: []].append((wbs, ProjectRecord(
                kind: .wbsNote, id: row.value("wbs_memo_id") ?? "", name: topic, text: note.text)))
        }

        let categories = names("COSTTYPE", "cost_type_id", "cost_type")
        for row in file.rows("PROJCOST") {
            guard let task = row.value("task_id") else { continue }
            expenses[task, default: []].append(Expense(
                id: row.value("cost_item_id") ?? "", name: row.value("cost_name") ?? "",
                category: row.value("cost_type_id").map { categories[$0] ?? $0 },
                budgetedCost: row.number("target_cost") ?? 0, actualCost: row.number("act_cost") ?? 0,
                remainingCost: row.number("remain_cost") ?? 0, budgetedUnits: row.number("target_qty"),
                unitName: row.value("qty_name"), pricePerUnit: row.number("cost_per_qty"),
                vendor: row.value("vendor_name"), description: row.value("cost_descr").map(HTMLText.plain)))
        }

        for row in file.rows("TASKPROC") {
            guard let task = row.value("task_id") else { continue }
            steps[task, default: []].append(Step(
                id: row.value("proc_id") ?? "", name: row.value("proc_name") ?? "",
                sequence: Int(row.value("seq_num") ?? "") ?? 0, weight: row.number("proc_wt"),
                percentComplete: row.number("complete_pct"), isComplete: row.flag("complete_flag"),
                description: row.value("proc_descr").map(HTMLText.plain)))
        }
        for key in steps.keys { steps[key]!.sort { $0.sequence < $1.sequence } }

        for row in file.rows("PROJISSU") {
            var details: [String: String] = [:]
            details["Priority"] = row.value("priority_type").map { RecordLabels.priority[$0] ?? $0 }
            details["Identified"] = row.date("add_date")?.dayText
            details["Identified by"] = row.value("add_by_name")
            details["Resolved"] = row.date("resolv_date")?.dayText
            byProject[row.value("proj_id") ?? "", default: []].append(ProjectRecord(
                kind: .issue, id: row.value("issue_id") ?? "", name: row.value("issue_name") ?? "",
                status: row.value("status_code").map { RecordLabels.issueStatus[$0] ?? $0 },
                text: row.value("issue_notes").map(HTMLText.plain), details: details,
                activityIDs: row.value("task_id").map { [$0] } ?? []))
        }

        // P6 has named its risk table both ways.
        let riskTypes = names("RISKTYPE", "risk_type_id", "risk_type")
        var riskActivities: [String: [String]] = [:]
        for row in file.rows("TASKRISK") {
            if let risk = row.value("risk_id"), let task = row.value("task_id") { riskActivities[risk, default: []].append(task) }
        }
        for row in Array(file.rows("PRORISK")) + Array(file.rows("PROJRISK")) {
            let id = row.value("risk_id") ?? ""
            var details: [String: String] = [:]
            details["Category"] = row.value("risk_type_id").map { riskTypes[$0] ?? $0 }
            details["Cause"] = row.value("risk_cause").map(HTMLText.plain)
            details["Effect"] = row.value("risk_effect").map(HTMLText.plain)
            details["Notes"] = row.value("notes").map(HTMLText.plain)
            details["Response"] = row.value("response_type")
            details["Identified"] = row.date("add_date")?.dayText
            byProject[row.value("proj_id") ?? "", default: []].append(ProjectRecord(
                kind: .risk, id: id, key: row.value("risk_code"), name: row.value("risk_name") ?? "",
                status: row.value("status_code").map { RecordLabels.riskStatus[$0] ?? $0 },
                text: row.value("risk_desc").map(HTMLText.plain), details: details,
                activityIDs: riskActivities[id] ?? []))
        }

        let documentCategories = names("DOCCATG", "doc_catg_id", "doc_catg_name")
        let documentStatuses = names("DOCSTAT", "doc_status_id", "doc_status_code")
        var documentLinks: [String: (activities: [String], workProduct: Bool)] = [:]
        for row in file.rows("TASKDOC") {
            guard let document = row.value("doc_id") else { continue }
            if let task = row.value("task_id") { documentLinks[document, default: ([], false)].activities.append(task) }
            if row.flag("wp_flag") { documentLinks[document, default: ([], false)].workProduct = true }
        }
        for row in file.rows("DOCUMENT") {
            let id = row.value("doc_id") ?? ""
            var details: [String: String] = [:]
            details["Reference"] = row.value("doc_short_name")
            details["Version"] = row.value("version_name")
            details["Author"] = row.value("author_name")
            details["Revised"] = row.date("doc_date")?.dayText
            details["Category"] = row.value("doc_catg_id").map { documentCategories[$0] ?? $0 }
            details["Deliverable"] = row.flag("deliv_flag") ? "yes" : nil
            details["Work product"] = documentLinks[id]?.workProduct == true ? "yes" : nil
            details["Location"] = row.value("public_loc") ?? row.value("private_loc")
            byProject[row.value("proj_id") ?? "", default: []].append(ProjectRecord(
                kind: .document, id: id, key: row.value("doc_short_name") ?? row.value("doc_name"),
                name: row.value("doc_name") ?? "",
                status: row.value("doc_status_id").map { documentStatuses[$0] ?? $0 },
                text: row.value("doc_content").map(HTMLText.plain), details: details,
                activityIDs: documentLinks[id]?.activities ?? []))
        }
    }

    /// A project's records, with its WBS notes keyed by their node's path.
    func records(of project: String, wbs: [WBSNode]) -> [ProjectRecord] {
        let paths = Project.paths(Dictionary(wbs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }))
        let notes = (wbsNotes[project] ?? []).map { note in
            let path = paths[note.wbs].map { $0.isEmpty ? "(project)" : $0 } ?? "[\(note.wbs)]"
            let r = note.record
            return ProjectRecord(kind: .wbsNote, id: r.id, key: "\(path) \(r.name)", name: r.name, text: r.text,
                                 details: ["WBS": path])
        }
        return (byProject[project] ?? []) + notes
    }
}
