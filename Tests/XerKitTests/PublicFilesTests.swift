import Foundation
import Testing
@testable import XerKit

/// Public exports from other projects' test data, if given: `XERKIT_PUBLIC=<folder> swift test --filter PublicFiles`.
/// Each file is read and described; an XER and XML pair of the same project (`name.xer`, `name.xml`) is compared.
@Suite struct PublicFiles {
    static let folder = ProcessInfo.processInfo.environment["XERKIT_PUBLIC"]

    @Test(.enabled(if: folder != nil))
    func readEach() throws {
        let urls = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: Self.folder!), includingPropertiesForKeys: nil)
            .filter { ["xer", "xml"].contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for url in urls {
            let name = url.lastPathComponent.padding(toLength: 40, withPad: " ", startingAt: 0)
            do {
                let schedule = try Schedule(contentsOf: url)
                for project in schedule.projects + schedule.baselines {
                    let assignments = project.activities.flatMap(\.assignments)
                    let calendars = project.calendars.values
                    print("\(name) \(project.isBaseline ? "baseline" : "project ") \(project.code): "
                          + "\(project.activities.count) activities, \(project.relationships.count) links, "
                          + "calendars \(calendars.filter { $0.pattern != nil }.count)/\(calendars.count) read, "
                          + "\(assignments.count) assignments (\(assignments.filter { $0.resourceID == nil }.count) role only), "
                          + "codes on \(project.activities.filter { !$0.codes.isEmpty }.count), "
                          + "fields on \(project.activities.filter { !$0.userFields.isEmpty }.count), "
                          + "longest path \(project.longestPath.count)\(project.longestPathIsTraced ? " traced" : ""), "
                          + "critical \(project.criticalActivities.count), finish \(project.scheduledFinish?.dayText ?? "none")")
                    if let baseline = schedule.baseline(of: project) {
                        let variance = project.variance(against: baseline)
                        let late = variance.compactMap(\.finishWorkingDays).filter { $0 > 0 }
                        print("\(name)   baseline \(baseline.code): \(variance.count) activities matched, "
                              + "\(late.count) finishing later, by up to \(Format.number(late.max() ?? 0)) working days")
                    }
                }
                if schedule.projects.isEmpty { print("\(name) no projects") }
                var checks: [String] = []
                if url.pathExtension.lowercased() == "xer" {
                    let original = try Data(contentsOf: url)
                    let written = XerWriter(try XerFile(data: original)).data()
                    if written == original { checks.append("writes back identical") } else {
                        let a = [UInt8](original), b = [UInt8](written)
                        let i = (0..<min(a.count, b.count)).first { a[$0] != b[$0] } ?? min(a.count, b.count)
                        func show(_ bytes: [UInt8]) -> String {
                            String(decoding: bytes[max(0, i - 12)..<min(bytes.count, i + 12)], as: UTF8.self).debugDescription
                        }
                        checks.append("WRITES BACK DIFFERENT at \(i) of \(a.count)/\(b.count): \(show(a)) vs \(show(b))")
                    }
                }
                for project in schedule.projects {
                    let assignments = project.activities.flatMap(\.assignments)
                    guard !assignments.isEmpty else { continue }
                    let spread = project.resourceProfile(by: .week).reduce(0) { $0 + $1.units }
                    let total = assignments.reduce(0) { $0 + $1.unitsAtCompletion }
                    checks.append("spread \(Format.number(spread)) of \(Format.number(total)) units"
                                  + (abs(spread - total) < 0.01 ? "" : " MISMATCH"))
                    let rated = project.resources.values.filter { !$0.rates.isEmpty }
                    checks.append("\(rated.count) of \(project.resources.count) resources with rates, prices on "
                                  + "\(assignments.filter { ($0.pricePerUnit ?? 0) > 0 }.count) assignments")
                    if let baseline = schedule.baseline(of: project) {
                        let summary = ProgrammeDiff(old: baseline, new: project).summary()
                        checks.append("summary against baseline: \(summary.markdown().count) characters")
                    }
                }
                if !checks.isEmpty { print("\(name)   " + checks.joined(separator: "; ")) }
            } catch {
                print("\(name) refused: \(error)")
            }
        }

        // The same project exported both ways should read the same.
        for xer in urls where xer.pathExtension == "xer" {
            let xml = xer.deletingPathExtension().appendingPathExtension("xml")
            guard FileManager.default.fileExists(atPath: xml.path) else { continue }
            let a = try Schedule(contentsOf: xer).projects[0], b = try Schedule(contentsOf: xml).projects[0]
            let d = ProgrammeDiff(old: a, new: b)
            let fields = d.activitiesChanged.flatMap(\.changes).map { "\($0.field.rawValue)\($0.detail.map { " " + $0 } ?? ""): \($0.old ?? "none") → \($0.new ?? "none")" }
            print("XER and XML of \(xer.deletingPathExtension().lastPathComponent): data date \(d.dataDateMoveDays ?? .nan), "
                  + "finish \(d.finishMoveDays ?? .nan); activities +\(d.activitiesAdded.count) −\(d.activitiesRemoved.count), "
                  + "changed \(d.activitiesChanged.count); links +\(d.relationshipsAdded.count) −\(d.relationshipsRemoved.count) "
                  + "~\(d.relationshipsChanged.count); calendars +\(d.calendarsAdded) −\(d.calendarsRemoved) ~\(d.calendarsChanged.map(\.name)); "
                  + "resources ~\(d.resourcesChanged.count); lag calendar \(a.lagCalendar) / \(b.lagCalendar)")
            for line in Set(fields).sorted().prefix(12) { print("    \(line)") }
        }
    }
}
