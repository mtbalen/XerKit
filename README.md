# XerKit

XerKit reads and writes Primavera P6 schedules (`.xer` files and P6 XML) without needing P6. It can:

- show what's in a schedule
- reschedule it and check the result against the dates P6 saved
- compare two updates and say what changed and why the finish moved
- run a time impact analysis or a windows analysis
- convert an XER file to P6 XML

It's written in Swift with no dependencies, and comes as a command-line tool (`xerkit`) and a Swift library.

## Command line

On a Mac, download `xerkit-macos.zip` from the [latest release](https://github.com/mtbalen/XerKit/releases/latest),
unzip it and run `xerkit`. Or build it yourself with Swift 6.1 or later:

```sh
git clone https://github.com/mtbalen/XerKit.git
cd XerKit
swift build -c release
cp .build/release/xerkit /usr/local/bin/   # optional
```

Then:

```sh
xerkit info "Update 11.xer"                          # projects, activity count, data date, finish
xerkit activities "Update 11.xer" > activities.csv   # every activity with its dates and float
xerkit check "Update 11.xer"                         # reschedule and compare with P6's dates
xerkit compare "Update 10.xer" "Update 11.xer"       # what changed, as a Markdown summary
xerkit compare "Update 10.xer" "Update 11.xer" --full --json > changes.json
xerkit windows "Update 09.xer" "Update 10.xer" "Update 11.xer"
xerkit xml "Update 11.xer" -o "Update 11.xml"
```

Add `--json` to get JSON instead of text or CSV. If a file has more than one project, the largest is used unless
you pass `--project CODE`. `xerkit activities --rescheduled` gives XerKit's own dates instead of the ones P6 saved.
Run `xerkit help` for the full list.

Large exports (over 100 MB) read and check in a couple of seconds.

## Swift library

Add the package to your project:

```swift
.package(url: "https://github.com/mtbalen/XerKit", from: "0.1.0")
```

Then:

```swift
import XerKit

let old = try Schedule(contentsOf: URL(fileURLWithPath: "Update 10.xer")).projects[0]
let new = try Schedule(contentsOf: URL(fileURLWithPath: "Update 11.xer")).projects[0]

// Compare two updates.
let diff = ProgrammeDiff(old: old, new: new)
diff.finishMoveDays                  // e.g. +11.9 calendar days
diff.finishMoveWorkingDays           // e.g. +11.7 working days
print(diff.summary().markdown())     // the short version
print(diff.markdown(limit: nil))     // every change

// Reschedule and check against P6.
let check = new.checkSchedule()
check.isExact                        // true if every date matches P6 to the minute
check.different                      // the activities that don't

// Time impact analysis: add a fragnet and see how far the finish moves.
let impact = try new.timeImpact(of: Fragnet(name: "Late steel drawings",
    activities: [.init(code: "TIA-01", name: "Drawings reissued", durationHours: 80)],
    links: [.init(predecessor: "TIA-01", successor: "STL-1040")]))
impact.delayWorkingDays

// Windows analysis across updates.
print(try WindowsAnalysis(updates: [old, new]).markdown())

// Write P6 XML.
let xml = try XerFile(contentsOf: URL(fileURLWithPath: "Update 11.xer")).p6XML()
```

The main types:

| Type | What it's for |
| --- | --- |
| `XerFile` | The raw tables in an export. Reads XER (Windows-1252 or UTF-8) and P6 XML. |
| `XerWriter` | Writes an export back out. An untouched file comes back byte for byte. |
| `Schedule`, `Project`, `Activity` | Activities, relationships, calendars, WBS, codes, user fields, resources, baselines, notes, steps, expenses, issues and risks. |
| `WorkPattern` | A calendar's working time, for counting working days between dates. |
| `ProgrammeDiff`, `DiffSummary` | The comparison between two updates, in full and in short. |
| `project.rescheduled()`, `checkSchedule()` | XerKit's own forward and backward pass, and how it compares with P6. |
| `timeImpact(of:)`, `WindowsAnalysis` | Delay analysis. |
| `spread(_:of:by:)`, `resourceProfile(_:by:)` | Resource units and cost by day, week or month. |

## Comparing updates

A comparison covers:

- the data date and finish, and how far each moved, in calendar and working days
- activities added, removed and changed (names, dates, durations, float, constraints, codes and more)
- relationships added, removed and changed
- actual dates that were changed or removed after being reported
- changes to calendars and resources
- activities joining or leaving the critical path
- things worth checking: rewritten actuals, deleted progress, changed durations, new constraints, logic changed
  between finished activities, and actual dates after the data date

Activities are matched by Activity ID, not P6's internal ids, because those change when a schedule is copied or
imported.

The full comparison of two big updates can list thousands of activities that only moved because something before
them did. The summary keeps the parts worth reading first:

- the headline dates and checks
- the longest path, with how much of each activity's movement started at that activity
- the activities where a delay (or a gain) began
- edits made by hand, with the same edit across many activities shown once
- logic changes on the critical path

The summary is built by fixed rules, so the same two files always give the same summary. On large updates it is
usually around 1% of the length of the full report.

## How close to P6

XerKit reschedules each file and compares its dates with the ones P6 saved in it. In testing, over 99% of activity
dates match P6's to the minute, and the project finish matches. Where they don't, the most common reason is that P6's
own dates in the file disagree with each other, usually because the file was edited after P6 last scheduled it.
`check.p6Disagrees` lists those activities, and `check.different` lists every activity that doesn't match.

Files also write back byte for byte and convert to P6 XML and back with nothing lost.

## Not done yet

- **Resource levelling.**
- **Resource calendars when scheduling resource-dependent activities.** They're used for spreading but not for
  scheduling.
- **Multiple float paths.** XerKit keeps the float paths P6 saved but can't work them out itself yet.
- **A few longest-path differences.** Occasionally P6 counts overlapping start-to-start and finish-to-finish links
  as driving when, by its own dates, they have float.
- **Issues, risks, expenses, steps and role-only assignments** are tested only on files made in code.

## Testing on your own files

`swift test` runs the test suite. To check XerKit against your own exports without anything from them appearing in
the output (it prints only counts and timings):

```sh
XERKIT_OLD="Update 10.xer" XERKIT_NEW="Update 11.xer" swift test -c release --filter RealFiles
XERKIT_PUBLIC=<folder> swift test --filter PublicFiles
XERKIT_LIST=<file listing paths, one per line> swift test -c release --filter PrivateFiles
```

`.xer` files are ignored by git, so a real schedule can't be committed by accident.

## Licence

MIT.
