#!/usr/bin/env python3
"""Compare the same synthetic host update workload in isolated Vertical bundles."""

import argparse
import json
import math
from pathlib import Path
import plistlib
import statistics
import subprocess


def isolated_binary(bundle):
    with (bundle / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    if info["CFBundleIdentifier"] != "com.vertical.webkit.qa":
        raise ValueError(f"Expected an isolated Vertical QA bundle: {bundle}")
    return bundle / "Contents/MacOS" / info["CFBundleExecutable"]


def summary(values):
    ordered = sorted(values)
    return {
        "median": statistics.median(ordered),
        "p95": ordered[math.ceil(0.95 * len(ordered)) - 1],
        "min": ordered[0],
        "max": ordered[-1],
    }


def sample(binary):
    result = subprocess.run(
        [binary, "--qa-perf-host"], capture_output=True, text=True, timeout=30, check=True,
    )
    updates = []
    footprint = None
    for line in result.stdout.splitlines():
        if line.startswith("HOST_UPDATE_US "):
            updates.append(float(line.split()[1]))
        elif line.startswith("HOST_FOOTPRINT_MIB "):
            footprint = float(line.split()[1])
    if len(updates) != 280 or footprint is None:
        raise RuntimeError(f"Incomplete benchmark run for {binary}")
    return {"update_us": summary(updates), "host_footprint_mib": footprint}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline-debug", type=Path, required=True)
    parser.add_argument("--baseline-release", type=Path, required=True)
    parser.add_argument("--candidate-release", type=Path, required=True)
    parser.add_argument("--repetitions", type=int, default=7)
    options = parser.parse_args()
    if not 3 <= options.repetitions <= 30:
        parser.error("Use between 3 and 30 repetitions.")

    binaries = {
        name: isolated_binary(getattr(options, name))
        for name in ("baseline_debug", "baseline_release", "candidate_release")
    }
    rounds = {name: [] for name in binaries}
    names = list(binaries)
    for round_index in range(options.repetitions):
        offset = round_index % len(names)
        for name in names[offset:] + names[:offset]:
            rounds[name].append(sample(binaries[name]))

    output = {
        "workload": "240 synthetic tab models; 40 warm-up and 280 timed host updates per process",
        "webkit_attribution": "unavailable; no WebKit metrics are included",
        "measurements": {},
    }
    for name, runs in rounds.items():
        output["measurements"][name] = {
            "median_update_us_across_runs": summary([v["update_us"]["median"] for v in runs]),
            "p95_update_us_median_across_runs": statistics.median(v["update_us"]["p95"] for v in runs),
            "host_footprint_mib_across_runs": summary([v["host_footprint_mib"] for v in runs]),
            "runs": runs,
        }
    print(json.dumps(output, indent=2))


if __name__ == "__main__":
    main()
