#!/usr/bin/env python3
"""Capture on-demand macOS physical footprint, with explicit PID attribution."""
import argparse
import ctypes
import json
import subprocess
import time


WEBKIT_ROLES = ("WebContent", "GPU", "Networking", "WebExtension")


def webkit_pids():
    output = subprocess.check_output(["/bin/ps", "-axo", "pid=,comm="], text=True)
    processes = {}
    for line in output.splitlines():
        pid, executable = line.strip().split(maxsplit=1)
        for role in WEBKIT_ROLES:
            if executable.endswith("/com.apple.WebKit." + role):
                processes[int(pid)] = role
                break
    return processes


class RusageV0(ctypes.Structure):
    # Darwin's public <sys/resource.h>, RUSAGE_INFO_V0.
    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [
        (name, ctypes.c_uint64) for name in (
            "user_time", "system_time", "idle_wakeups", "interrupt_wakeups",
            "pageins", "wired_size", "resident_size", "phys_footprint",
            "start_abstime", "exit_abstime",
        )
    ]


rusage = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True).proc_pid_rusage
rusage.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_void_p]
rusage.restype = ctypes.c_int


def snapshot(host, roles, attribution):
    rows = []
    for pid, role in sorted({**roles, host: "Host"}.items()):
        usage = RusageV0()
        available = rusage(pid, 0, ctypes.byref(usage)) == 0
        rows.append({
            "pid": pid,
            "role": role,
            "start_abstime": usage.start_abstime if available else None,
            "physical_footprint_bytes": usage.phys_footprint if available else None,
            "errno": None if available else ctypes.get_errno(),
        })
    return {"monotonic_seconds": time.monotonic(), "attribution": attribution, "processes": rows}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("inventory", help="List WebKit PID-to-role mappings without measuring memory")
    measure = commands.add_parser("snapshot")
    measure.add_argument("host", type=int)
    measure.add_argument("--webkit", nargs="+", type=int, default=[])
    measure.add_argument("--exclude-inventory", type=argparse.FileType())
    args = parser.parse_args()
    if args.command == "inventory":
        print(json.dumps(webkit_pids()))
        return
    if args.host <= 0:
        parser.error("The host must be a positive PID")
    if args.webkit and args.exclude_inventory:
        parser.error("Supply explicit WebKit PIDs or a prelaunch inventory")
    current = webkit_pids()
    if args.exclude_inventory:
        previous = {int(pid) for pid in json.load(args.exclude_inventory)}
        roles = {pid: role for pid, role in current.items() if pid not in previous}
        attribution = "new WebKit PID candidates since inventory; ownership unverified"
    else:
        roles = {pid: current.get(pid, "Unknown or exited WebKit PID") for pid in args.webkit}
        attribution = "operator-supplied WebKit PIDs" if roles else "host only"
    print(json.dumps(snapshot(args.host, roles, attribution), indent=2))


if __name__ == "__main__":
    main()
