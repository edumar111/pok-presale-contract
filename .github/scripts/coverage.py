#!/usr/bin/env python3
"""Checks the coverage threshold of every contract in src/ from an lcov report.

Fails if any file in src/ is below the threshold in lines or branches, if the report has no
measurable lines for one of them, or if a .sol file in src/ on disk is missing from the report
(except src/interfaces/, which has no executable code). A file without branches (BRF = 0) has
nothing to measure in that column and meets it. Run it from the repository root.

Usage: forge coverage --report lcov --no-match-coverage '^(test|script)/' --no-match-path 'test/fork/*'
       python3 .github/scripts/coverage.py [lcov.info] [threshold]

If GITHUB_STEP_SUMMARY is set, the table is also added to the job summary.
"""
import os
import sys
from pathlib import Path

PREFIX = "src/"
NO_CODE = "src/interfaces/"
FIELDS = ("LF", "LH", "BRF", "BRH")


def read(path):
    """Returns {file: {LF, LH, BRF, BRH}}, adding up all the records of each file."""
    files, current = {}, None
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        key, _, value = line.partition(":")
        if key == "SF":
            current = files.setdefault(value, dict.fromkeys(FIELDS, 0))
        elif key in FIELDS and current is not None:
            current[key] += int(value)
        elif line == "end_of_record":
            current = None
    return files


def meets(covered, total, threshold):
    return covered * 100 >= threshold * total


def cell(covered, total):
    return f"{covered * 100 / total:.2f}% ({covered}/{total})" if total else "nothing to measure"


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "lcov.info"
    threshold = float(sys.argv[2]) if len(sys.argv) > 2 else 95.0

    files = {f: d for f, d in read(path).items() if f.startswith(PREFIX)}
    if not files:
        sys.exit(f"{path} contains no files from {PREFIX}; there is no coverage to check.")

    rows, failures = [], []
    for file, d in sorted(files.items()):
        ok = d["LF"] > 0 and meets(d["LH"], d["LF"], threshold) and meets(d["BRH"], d["BRF"], threshold)
        if not ok:
            failures.append(file)
        rows.append(f"| {'✅' if ok else '❌'} | `{file}` | {cell(d['LH'], d['LF'])} | {cell(d['BRH'], d['BRF'])} |")

    table = "\n".join(
        [f"### Coverage of `{PREFIX}` (threshold: {threshold:g}% of lines and branches per contract)", "",
         "| | File | Lines | Branches |", "|---|---|---|---|", *rows, ""]
    )
    print(table)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as f:
            f.write(table + "\n")

    on_disk = {f.as_posix() for f in Path(PREFIX).rglob("*.sol")}
    missing = sorted(f for f in on_disk - set(files) if not f.startswith(NO_CODE))
    if missing:
        sys.exit("Contracts in src/ missing from the report: " + ", ".join(missing))
    if failures:
        sys.exit(f"Coverage below {threshold:g}% in: " + ", ".join(failures))


if __name__ == "__main__":
    main()
