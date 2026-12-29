#!/usr/bin/env python3
"""Prints the simulator to test on: an iPhone with the newest iOS there is, or ("older") an iPhone 16 with iOS 18."""
import json, re, subprocess, sys


def simctl(*args):
    return subprocess.check_output(["xcrun", "simctl", *args], text=True)


def version(runtime):
    return tuple(int(x) for x in re.findall(r"\d+", runtime.split("iOS-")[-1]))


devices = json.loads(simctl("list", "-j", "devices", "available", "iPhone"))["devices"]
phones = sorted(((version(r), d["name"], d["udid"]) for r, l in devices.items() if "iOS" in r for d in l), key=lambda p: p[0])
if sys.argv[1:] == ["older"]:
    old = [p for p in phones if p[0][0] == 18]
    if not old:
        runtime = [r["identifier"] for r in json.loads(simctl("list", "-j", "runtimes"))["runtimes"] if "iOS-18" in r["identifier"]][-1]
        print(simctl("create", "iPhone 16", "com.apple.CoreSimulator.SimDeviceType.iPhone-16", runtime).strip())
        sys.exit()
    print(next((p for p in old if p[1] == "iPhone 16"), old[-1])[2])
else:
    new = [p for p in phones if p[0] == phones[-1][0]]
    print(next((p for p in new if p[1].startswith("iPhone 16")), new[0])[2])
