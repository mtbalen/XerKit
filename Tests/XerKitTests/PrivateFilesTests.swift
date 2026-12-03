import Foundation
import Testing
@testable import XerKit

/// Private files, if given as a list of paths (one per line): `XERKIT_LIST=<list> swift test --filter PrivateFiles`.
/// Prints counts and timings only, never names, codes or dates, so the output can be shared. Files are labelled by
/// their folder's position in the list and their own, and each update is compared with the latest earlier one in the
/// same folder that shares most of its Activity IDs.
@Suite struct PrivateFiles {
    static let list = ProcessInfo.processInfo.environment["XERKIT_LIST"]
    static let groupUnder = ProcessInfo.processInfo.environment["XERKIT_GROUP_UNDER"]

    @Test(.enabled(if: list != nil))
    func readEach() throws {
        let paths = try String(contentsOfFile: Self.list!, encoding: .utf8).split(separator: "\n").map(String.init)
        var folders: [String: Int] = [:]
        var updates: [String: [(day: Int, label: String, project: Project)]] = [:]
        var problems: [String] = []
        var count = 0
        let clock = ContinuousClock()
        for path in paths {
            let url = URL(fileURLWithPath: path)
            // The case: the folder just inside one whose name starts with XERKIT_GROUP_UNDER, if that's given and
            // the path has one, else the file's own folder.
            let parts = url.pathComponents
            let folder = Self.groupUnder.flatMap { under in
                parts.firstIndex { $0.hasPrefix(under) }.flatMap { $0 + 1 < parts.count - 1 ? parts[$0 + 1] : nil }
            } ?? url.deletingLastPathComponent().path
            let f = folders[folder] ?? folders.count + 1
            folders[folder] = f
            count += 1
            let label = "F\(f) #\(count)"
            do {
                let original = try Data(contentsOf: url)
                var schedule: Schedule!
                let read = try clock.measure { schedule = try Schedule(try XerFile(data: original)) }
                let written = XerWriter(try XerFile(data: original)).data()
                var line = "\(label): \(original.count / 1024) KB read in \(read), "
                    + (written == original ? "writes back identical" : "WRITES BACK DIFFERENT")
                if written != original { problems.append("\(label) write-back") }
                // Through P6 XML and back: every project should read the same.
                var xml = Data(), back: Schedule!
                let toXML = try clock.measure {
                    xml = try XerFile(data: original).p6XML()
                    back = try Schedule(XerFile(data: xml))
                }
                var lost: [String] = []
                for project in schedule.projects {
                    guard let other = back.projects.first(where: { $0.code == project.code }) else { lost.append("project"); continue }
                    let d = ProgrammeDiff(old: project, new: other)
                    let counts = [("activities", d.activitiesAdded.count + d.activitiesRemoved.count + d.activitiesChanged.count),
                                  ("links", d.relationshipsAdded.count + d.relationshipsRemoved.count + d.relationshipsChanged.count),
                                  ("calendars", d.calendarsAdded.count + d.calendarsRemoved.count + d.calendarsChanged.count),
                                  ("resources", d.resourcesChanged.count),
                                  ("records", d.recordsAdded.count + d.recordsRemoved.count + d.recordsChanged.count)]
                    lost += counts.filter { $0.1 > 0 }.map { "\($0.1) \($0.0)" }
                    if project.schedulingOptions != other.schedulingOptions { lost.append("options") }
                    let fields = zip(project.activities, other.activities).filter { $0.userFields != $1.userFields || $0.codes != $1.codes }
                    if !fields.isEmpty { lost.append("\(fields.count) codes/fields") }
                    if let diff = d.activitiesChanged.first { lost.append("e.g. " + Set(diff.changes.map(\.field.rawValue)).sorted().joined(separator: "/")) }
                }
                if back.baselines.count != schedule.baselines.count { lost.append("baselines") }
                line += "; P6 XML \(xml.count / 1024) KB there and back in \(toXML), "
                    + (lost.isEmpty ? "reads the same" : "DIFFERS: " + lost.joined(separator: ", "))
                if !lost.isEmpty { problems.append("\(label) xml") }
                for project in schedule.projects {
                    let assignments = project.activities.flatMap(\.assignments)
                    let calendars = project.calendars.values
                    let parts: [String] = [
                        "\(project.activities.count) activities", "\(project.relationships.count) links",
                        "calendars \(calendars.filter { $0.pattern != nil }.count)/\(calendars.count) read",
                        "\(assignments.count) assignments (\(assignments.filter { $0.resourceID == nil }.count) role only, \(assignments.filter { $0.curveID != nil }.count) curved)",
                        "codes on \(project.activities.filter { !$0.codes.isEmpty }.count)",
                        "fields on \(project.activities.filter { !$0.userFields.isEmpty }.count)",
                        "longest path \(project.longestPath.count)\(project.longestPathIsTraced ? " traced" : "")",
                        "critical \(project.criticalActivities.count)",
                        "notes on \(project.activities.filter { !$0.notes.isEmpty }.count) (\(project.activities.flatMap(\.notes).filter { $0.text.isEmpty }.count) empty as text)",
                        "expenses \(project.activities.flatMap(\.expenses).count)", "steps \(project.activities.flatMap(\.steps).count)",
                        "records " + ProjectRecord.Kind.allCases.map { k in "\(k.rawValue) \(project.records.filter { $0.kind == k }.count)" }.joined(separator: " "),
                    ]
                    line += "\n    " + parts.joined(separator: ", ")
                    if calendars.contains(where: { $0.pattern == nil }) { problems.append("\(label) calendar unread") }
                    if !assignments.isEmpty {
                        let spread = project.resourceProfile(by: .month).reduce(0) { $0 + $1.units }
                        let total = assignments.reduce(0) { $0 + $1.unitsAtCompletion }
                        let ok = abs(spread - total) < max(0.01, total * 1e-9)
                        line += "; spread " + (ok ? "adds up" : "MISMATCH \(spread) vs \(total)")
                        if !ok { problems.append("\(label) spread") }
                    }
                    var check: ScheduleCheck!
                    let scheduling = clock.measure { check = project.checkSchedule() }
                    func pct(_ n: Int) -> String { check.activities == 0 ? "-" : "\(n * 100 / check.activities)%" }
                    line += "\n    rescheduled in \(scheduling): \(check.activities) open, same as P6: early start \(pct(check.sameEarlyStart)), "
                        + "early finish \(pct(check.sameEarlyFinish)), late finish \(pct(check.sameLateFinish)), float \(pct(check.sameTotalFloat)); "
                        + "longest path P6 \(check.longestPathP6), XerKit \(check.longestPathXerKit), both \(check.longestPathBoth); "
                        + "finish \(check.finishXerKit.flatMap { f in check.finishP6.map { Format.signedDays(f.days(since: $0)) } } ?? "?"); "
                        + "loop links \(check.loopLinks); " + (check.isExact ? "EXACT" : "\(check.different.count) differ")
                        + "; P6's own dates disagree for \(check.p6Disagrees.count)"
                    if let baseline = schedule.baseline(of: project) {
                        let summary = ProgrammeDiff(old: baseline, new: project).summary()
                        line += "; against its baseline (\(baseline.activities.count) activities): summary "
                            + "\(summary.markdown().count) characters"
                    }
                    if let day = project.dataDate?.dayNumber {
                        updates["\(f)", default: []].append((day, label, project))
                    }
                }
                if !schedule.baselines.isEmpty { line += "\n    \(schedule.baselines.count) baselines bundled" }
                if schedule.projects.isEmpty { line += "\n    NO PROJECTS"; problems.append("\(label) no projects") }
                print(line)
            } catch {
                print("\(label): REFUSED \(error)")
                problems.append("\(label) refused")
            }
        }

        // Each project from one update to the next.
        var pairs = 0
        // P6 updates usually each have their own project code, so each is paired with the latest earlier one in the
        // same case that shares most of its Activity IDs.
        for (key, list) in updates.sorted(by: { $0.key < $1.key }) {
            let sorted = list.sorted { $0.day < $1.day }
            let ids = sorted.map { Set($0.project.activities.map(\.code)) }
            var unpaired = 0
            for i in sorted.indices {
                guard let j = sorted.indices[..<i].last(where: {
                    sorted[$0].day < sorted[i].day && ids[$0].intersection(ids[i]).count * 2 > max(ids[$0].count, ids[i].count)
                }) else { unpaired += 1; continue }
                let a = sorted[j], b = sorted[i]
                var diff: ProgrammeDiff!
                let time = clock.measure { diff = ProgrammeDiff(old: a.project, new: b.project) }
                let summary = diff.summary()
                let full = diff.markdown(limit: nil).count, short = summary.markdown().count
                pairs += 1
                let checks = Set(diff.checks.map(\.kind.rawValue)).sorted().joined(separator: ", ")
                let parts: [String] = [
                    "F\(key.split(separator: " ")[0]) \(a.label) → \(b.label): +\(Format.number(diff.dataDateMoveDays ?? 0))d data date",
                    "finish \(diff.finishMoveDays.map { Format.signedDays($0) } ?? "none")",
                    "+\(diff.activitiesAdded.count) −\(diff.activitiesRemoved.count) ~\(diff.activitiesChanged.count) activities",
                    "links +\(diff.relationshipsAdded.count) −\(diff.relationshipsRemoved.count) ~\(diff.relationshipsChanged.count)",
                    "\(diff.checks.count) checks (\(checks))",
                    "longest path \(diff.longestPath.count) (\(summary.movedApart.count) moved apart, \(summary.edited.count) edited)",
                    "notes changed on \(diff.activitiesChanged.filter { $0.changes.contains { $0.field == .note } }.count), records +\(diff.recordsAdded.count) −\(diff.recordsRemoved.count) ~\(diff.recordsChanged.count)",
                    "report \(full / 1000)k, summary \(short / 1000)k chars", "\(time)",
                ]
                print(parts.joined(separator: "; "))
                var fields: [String: Int] = [:]
                for change in summary.edited { for field in Set(change.changes.map(\.field.rawValue)) { fields[field, default: 0] += 1 } }
                print("      edited: \(summary.editedInBulk.count) in bulk; " + fields.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
                if diff.finishMoveDays == nil { problems.append("\(a.label)→\(b.label) no finish") }
                // The pair as a window, split by a half-step.
                var windows: WindowsAnalysis!
                let windowTime = try clock.measure { windows = try WindowsAnalysis(updates: [a.project, b.project]) }
                if let w = windows.windows.first, let h = w.halfStep {
                    let own = h.startFinish.flatMap { s in h.endFinish.map { b.project.workingDays(from: s, to: $0) ?? 0 } }
                    let parts = (h.progressWorkingDays ?? 0) + (h.revisionsWorkingDays ?? 0)
                    let adds = own.map { abs($0 - parts) < 0.01 } ?? false
                    if !adds { problems.append("\(a.label)→\(b.label) half-step") }
                    print("      window: P6 \(w.finishMoveWorkingDays.map(Format.signedDays) ?? "–") working, XerKit "
                        + "\(own.map(Format.signedDays) ?? "–") = progress \(h.progressWorkingDays.map(Format.signedDays) ?? "–") "
                        + "+ revisions \(h.revisionsWorkingDays.map(Format.signedDays) ?? "–")\(adds ? "" : " DOESN'T ADD UP"); "
                        + "checked against P6: \(h.isVerified ? "yes" : "no"); \(w.drivers.count) on the longest path in the window, \(w.drivers.filter { ($0.slipWorkingDays ?? 0) > 0 }.count) slipped; \(windowTime)")
                }
            }
            print("F\(key): \(unpaired) with no earlier update to compare with")
        }
        print("\(paths.count) files, \(pairs) consecutive pairs compared; problems: "
              + (problems.isEmpty ? "none" : problems.joined(separator: ", ")))
    }
}
