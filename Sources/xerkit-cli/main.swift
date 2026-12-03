import Foundation
import XerKit

let usage = """
xerkit: read, check and compare Primavera P6 exports (.xer or P6 XML).

Usage:
  xerkit info FILE                     The projects in the file: activities, data date, finish.
  xerkit activities FILE [--json]      Every activity with its dates and float, as CSV (or JSON).
  xerkit check FILE [--json]           Reschedule and compare with the dates P6 saved.
  xerkit compare OLD NEW [--full] [--json]
                                       What changed between two updates: a summary (or every
                                       change with --full) as Markdown, or as JSON.
  xerkit windows FILE FILE...          Windows analysis across updates, oldest to newest.
  xerkit xml FILE [-o OUT]             Write the file as P6 XML.

Options:
  --project CODE   The project to use, where a file has more than one (default: the largest).
  --rescheduled    With activities: XerKit's own dates instead of the ones P6 saved.
"""

struct Failure: Error, CustomStringConvertible { let description: String }

var args = Array(CommandLine.arguments.dropFirst())
@MainActor func flag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i)
    return true
}
@MainActor func option(_ names: String...) throws -> String? {
    guard let i = args.firstIndex(where: names.contains) else { return nil }
    guard i + 1 < args.count else { throw Failure(description: "\(args[i]) needs a value") }
    let value = args[i + 1]
    args.removeSubrange(i...i + 1)
    return value
}

func load(_ path: String) throws -> Schedule {
    let url = URL(fileURLWithPath: path)
    var folder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) else { throw Failure(description: "no such file: \(path)") }
    guard !folder.boolValue else { throw Failure(description: "\(path) is a folder, not a file") }
    do { return try Schedule(contentsOf: url) } catch {
        throw Failure(description: "couldn't read \(path) as a P6 export: \(error)")
    }
}

func pick(_ schedule: Schedule, _ code: String?, in path: String) throws -> Project {
    if let code {
        guard let p = schedule.projects.first(where: { $0.code == code }) else {
            throw Failure(description: "\(path) has no project \(code) (it has \(schedule.projects.map(\.code).joined(separator: ", ")))")
        }
        return p
    }
    guard let p = schedule.projects.max(by: { $0.activities.count < $1.activities.count }) else {
        throw Failure(description: "\(path) has no projects")
    }
    return p
}

func out(_ text: String) { FileHandle.standardOutput.write(Data((text.hasSuffix("\n") ? text : text + "\n").utf8)) }
func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self)
}
func encode<T: Encodable>(_ value: T) throws -> String {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys]
    return String(decoding: try e.encode(value), as: UTF8.self)
}
func csv(_ field: String) -> String {
    field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" })
        ? "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : field
}
func date(_ d: XerDate?) -> String { d?.description ?? "" }
func number(_ x: Double?) -> String { x.map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? "" }

@MainActor func run() throws {
    guard let command = args.first else { out(usage); return }
    args.removeFirst()
    if command == "help" || command == "--help" || command == "-h" { out(usage); return }
    let asJSON = flag("--json")
    let full = flag("--full")
    let rescheduled = flag("--rescheduled")
    let project = try option("--project")
    let output = try option("-o", "--output")
    if let unknown = args.first(where: { $0.hasPrefix("-") }) { throw Failure(description: "unknown option \(unknown)") }

    switch command {
    case "info":
        guard args.count == 1 else { throw Failure(description: "info takes one file") }
        let schedule = try load(args[0])
        let rows: [[String: Any]] = schedule.projects.map { p in
            ["code": p.code, "name": p.name ?? "", "activities": p.activities.count, "relationships": p.relationships.count,
             "data_date": date(p.dataDate), "finish": date(p.scheduledFinish), "calendars": p.calendars.count]
        }
        if asJSON { out(try json(["projects": rows, "baselines": schedule.baselines.count])); return }
        for p in schedule.projects {
            out("\(p.code)\(p.name.map { "  \($0)" } ?? "")")
            out("  \(p.activities.count) activities, \(p.relationships.count) relationships, \(p.calendars.count) calendars")
            out("  data date \(date(p.dataDate)), finish \(date(p.scheduledFinish))")
        }
        if !schedule.baselines.isEmpty { out("\(schedule.baselines.count) baselines bundled") }

    case "activities":
        guard args.count == 1 else { throw Failure(description: "activities takes one file") }
        var p = try pick(try load(args[0]), project, in: args[0])
        if rescheduled { p = p.rescheduled().project }
        let fields = ["id", "name", "wbs", "type", "status", "original_duration_h", "remaining_duration_h",
                      "actual_start", "actual_finish", "early_start", "early_finish", "late_start", "late_finish",
                      "total_float_h", "free_float_h", "longest_path"]
        let rows: [[String]] = p.activities.map { a in
            [a.code, a.name, p.wbsPath(a.wbsID) ?? "", a.type.label, a.status.label, number(a.originalDurationHours),
             number(a.remainingDurationHours), date(a.actualStart), date(a.actualFinish), date(a.earlyStart),
             date(a.earlyFinish), date(a.lateStart), date(a.lateFinish), number(a.totalFloatHours),
             number(a.freeFloatHours), a.onLongestPath ? "Y" : "N"]
        }
        if asJSON {
            // Numbers as numbers, flags as booleans, and empty values as null.
            let typed: [[String: Any]] = rows.map { row in
                Dictionary(uniqueKeysWithValues: zip(fields, row).map { field, value -> (String, Any) in
                    if field == "longest_path" { return (field, value == "Y") }
                    if value.isEmpty { return (field, NSNull()) }
                    if field.hasSuffix("_h"), let x = Double(value) { return (field, x) }
                    return (field, value)
                })
            }
            out(try json(typed))
            return
        }
        out(([fields] + rows).map { $0.map(csv).joined(separator: ",") }.joined(separator: "\n"))

    case "check":
        guard args.count == 1 else { throw Failure(description: "check takes one file") }
        let p = try pick(try load(args[0]), project, in: args[0])
        let check = p.checkSchedule()
        if asJSON { out(try encode(check)); return }
        out(check.summary)
        if !check.different.isEmpty {
            out("Different: " + check.different.prefix(20).joined(separator: ", ") + (check.different.count > 20 ? ", …" : ""))
        }
        out("Longest path: P6 \(check.longestPathP6), XerKit \(check.longestPathXerKit), both \(check.longestPathBoth).")

    case "compare":
        guard args.count == 2 else { throw Failure(description: "compare takes two files: the older update, then the newer") }
        let old = try pick(try load(args[0]), project, in: args[0])
        let new = try pick(try load(args[1]), project, in: args[1])
        let diff = ProgrammeDiff(old: old, new: new)
        if full {
            out(asJSON ? String(decoding: try diff.json(), as: UTF8.self) : diff.markdown(limit: nil))
        } else {
            let summary = diff.summary()
            out(asJSON ? String(decoding: try summary.json(), as: UTF8.self) : summary.markdown())
        }

    case "windows":
        guard args.count >= 2 else { throw Failure(description: "windows takes two or more files") }
        let updates = try args.map { try pick(try load($0), project, in: $0) }
        out(try WindowsAnalysis(updates: updates).markdown())

    case "xml":
        guard args.count == 1 else { throw Failure(description: "xml takes one file") }
        let data = try XerFile(contentsOf: URL(fileURLWithPath: args[0])).p6XML()
        if let output { try data.write(to: URL(fileURLWithPath: output)) } else { FileHandle.standardOutput.write(data) }

    default:
        throw Failure(description: "unknown command \(command); try xerkit help")
    }
}

do { try run() } catch {
    FileHandle.standardError.write(Data("xerkit: \(error)\n".utf8))
    exit(1)
}
