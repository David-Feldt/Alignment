#!/usr/bin/env python3
"""Run isolated regression probes against actual app sources; nonzero means failure.

Usage: python3 scripts/run_boundary_probes.py [--report /tmp/report.json]
Requires the Xcode Swift compiler. A numeric conversion trap is isolated in a
child process so the remaining probes still run. No app data is read or changed.
"""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCES = [
    "Sources/AlignmentKit/Models/DateKey.swift",
    "Sources/AlignmentKit/Models/GoalNumberField.swift",
    "Sources/AlignmentKit/Models/HealthData.swift",
    "Sources/AlignmentKit/Services/SleepMath.swift",
]
HARNESS = r'''
func check(_ condition: Bool, _ message: String) {
    if !condition { print("FAIL: \(message)"); failures += 1 }
}
var failures = 0
switch CommandLine.arguments[1] {
case "dates":
    let day = DateKey.date(from: "2026-03-04")!
    for clock in ["09:junk:30", "09:30:extra"] {
        let result = DateKey.dateTime(on: day, clock: clock)
        check(result == nil, "Invalid clock \(clock) accepted as \(String(describing: result))")
    }
    for key in ["2026-02-30", "2026-bad-03-04"] {
        let result = DateKey.date(from: key)
        check(result == nil, "Invalid date \(key) accepted as \(String(describing: result))")
    }
case "sleep-dst":
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    for (month, day) in [(3, 8), (11, 1)] {
        let date = calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
        let window = SleepMath.window(for: date, calendar: calendar)
        let expectedEnd = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: date)!
        check(window.end == expectedEnd,
              "2026-\(month)-\(day): expected sleep window end 18:00 local, got \(calendar.component(.hour, from: window.end)):00")
    }
case "number-overflow":
    // A plain digit string can be entered into the session-length field.
    let result = GoalNumberField.int(from: "999999999999999999999999")
    check(result == nil, "Out-of-range session length must be rejected, got \(String(describing: result))")
default:
    fatalError("Unknown probe")
}
if failures == 0 { print("PASS") }
exit(failures == 0 ? 0 : 1)
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    results = []
    with tempfile.TemporaryDirectory(prefix="alignment-boundary-probes-") as directory:
        directory = Path(directory)
        source = directory / "main.swift"
        binary = directory / "probes"
        source.write_text("\n".join((ROOT / name).read_text() for name in SOURCES) + HARNESS)
        subprocess.run(["xcrun", "swiftc", str(source), "-o", str(binary)], check=True)
        for probe in ["dates", "sleep-dst", "number-overflow"]:
            run = subprocess.run([str(binary), probe], capture_output=True, text=True, timeout=30)
            result = {
                "probe": probe,
                "status": "pass" if run.returncode == 0 else "fail",
                "returncode": run.returncode,
                "stdout": run.stdout,
                "stderr": run.stderr,
            }
            results.append(result)
            print(f"{probe}: {result['status'].upper()} (exit {run.returncode})")
            detail = run.stdout.strip()
            if not detail and run.stderr:
                detail = run.stderr.splitlines()[0]
            print(detail)
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(results, indent=2) + "\n")
    return 1 if any(r["status"] == "fail" for r in results) else 0


if __name__ == "__main__":
    raise SystemExit(main())
