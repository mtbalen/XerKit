/// How an activity's dates compare with its baseline's.
public struct BaselineVariance: Sendable, Codable, Hashable {
    public let code: String
    public let name: String
    public let baselineStart: XerDate?
    public let baselineFinish: XerDate?
    public let start: XerDate?
    public let finish: XerDate?
    /// Calendar days later than the baseline (negative: earlier).
    public let startDays: Double?
    public let finishDays: Double?
    /// Working days later than the baseline on the activity's calendar, if its calendar can be read.
    public let startWorkingDays: Double?
    public let finishWorkingDays: Double?
    public let critical: Bool
}

extension Project {
    /// Each activity's start and finish against a baseline's (from `Schedule.baseline(of:)`, or a baseline exported
    /// on its own), matched by Activity ID, in this project's order. Positive is later than the baseline: P6's own
    /// variance columns count the other way, baseline less current.
    public func variance(against baseline: Project) -> [BaselineVariance] {
        activities.compactMap { activity in
            guard let planned = baseline.activity(code: activity.code) else { return nil }
            func working(_ from: XerDate?, _ to: XerDate?) -> Double? {
                guard let from, let to else { return nil }
                return workingDays(from: from, to: to, for: activity)
            }
            return BaselineVariance(
                code: activity.code, name: activity.name, baselineStart: planned.start, baselineFinish: planned.finish,
                start: activity.start, finish: activity.finish,
                startDays: ProgrammeDiff.move(planned.start, activity.start),
                finishDays: ProgrammeDiff.move(planned.finish, activity.finish),
                startWorkingDays: working(planned.start, activity.start),
                finishWorkingDays: working(planned.finish, activity.finish), critical: isCritical(activity))
        }
    }
}
