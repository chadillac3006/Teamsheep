#!/usr/bin/env python3
"""Prints the crash reports the simulator's app left on this Mac: why, and what the thread was doing. For the deep workflow."""
import glob, json, os

found = sorted(glob.glob(os.path.expanduser("~/Library/Logs/DiagnosticReports/**/Teamsheep*.ips"), recursive=True))
print(len(found), "crash reports")
for path in found[:6]:
    text = open(path, errors="replace").read()
    body = json.loads(text[text.index("\n") + 1:])
    print("==", os.path.basename(path), body.get("exception"), body.get("termination"))
    print(json.dumps(body.get("asi"))[:3000])
    images = body.get("usedImages", [])

    def show(frames, most):
        for f in frames[:most]:
            i = f.get("imageIndex", -1)
            print("  ", images[i].get("name") if 0 <= i < len(images) else "?", f.get("symbol", hex(f.get("imageOffset", 0))), f.get("sourceFile", ""), f.get("sourceLine", ""))
    if body.get("lastExceptionBacktrace"):
        print("exception thrown at:"); show(body["lastExceptionBacktrace"], 40)
    for n, t in enumerate(body.get("threads", [])):
        ours = any(0 <= f.get("imageIndex", -1) < len(images) and "eamsheep" in str(images[f["imageIndex"]].get("name")) for f in t["frames"])
        if t.get("triggered") or ours:
            print("thread", n, "CRASHED" if t.get("triggered") else "", t.get("queue") or t.get("name") or ""); show(t["frames"], 45 if t.get("triggered") else 25)
