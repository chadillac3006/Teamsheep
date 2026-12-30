#!/usr/bin/env python3
"""Makes the "source" from which SideStore and AltStore install Teamsheep and offer its updates on the iPhone itself.

    scripts/make-source.py Teamsheep.ipa v0.3.0-test53 CHANGELOG.md apps.json

Puts this version on top of those already in apps.json (made when it isn't there). Everything about the app is read from the
.ipa: AltStore refuses one whose version or permissions aren't exactly what the source says. The release workflow keeps the
file on the branch "source"."""
import datetime, json, os, plistlib, re, sys, zipfile

REPO = "chadillac3006/Teamsheep"
RAW = f"https://raw.githubusercontent.com/{REPO}"
KEEP = 10
SHOTS = ["server", "stream", "chat", "golive", "person", "settings"]    # shown on the app's page, as in the README


def changes(path, tag):
    """The changelog's part about [tag], as plain text."""
    out, on = [], False
    for line in open(path, encoding="utf-8").read().split("\n"):
        if line.startswith("## "):
            on = line[3:].strip() == tag
        elif on:
            out.append(re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", line).replace("**", "").replace("`", ""))
    return "\n".join(out).strip()


def main():
    ipa, tag, log, out = sys.argv[1:5]
    with zipfile.ZipFile(ipa) as z:
        plists = [n for n in z.namelist() if re.match(r"^Payload/[^/]+\.app/(PlugIns/[^/]+\.appex/)?Info\.plist$", n)]
        infos = {n: plistlib.loads(z.read(n)) for n in plists}
    app = next(i for n, i in infos.items() if "/PlugIns/" not in n)
    privacy = {k: v for i in infos.values() for k, v in i.items() if re.match(r"^NS\w+UsageDescription$", k)}
    text = changes(log, tag)
    if not text:
        sys.exit(f"no changelog section for {tag}")
    now = {
        "version": app["CFBundleShortVersionString"], "buildVersion": app["CFBundleVersion"], "marketingVersion": tag.lstrip("v"),
        "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "localizedDescription": text, "downloadURL": f"https://github.com/{REPO}/releases/download/{tag}/Teamsheep.ipa",
        "size": os.path.getsize(ipa), "minOSVersion": app["MinimumOSVersion"],
    }
    before = []
    if os.path.exists(out):
        before = json.load(open(out, encoding="utf-8"))["apps"][0]["versions"]
    versions = [now] + [v for v in before if v["buildVersion"] != now["buildVersion"]]
    versions.sort(key=lambda v: int(v["buildVersion"]), reverse=True)
    for n in SHOTS:
        if not os.path.exists(os.path.join(os.path.dirname(os.path.abspath(__file__)), f"../docs/screenshots/{n}.png")):
            sys.exit(f"no picture {n}")
    icon = f"{RAW}/main/App/Sources/Assets.xcassets/AppIcon.appiconset/ICON"
    folder = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../App/Sources/Assets.xcassets/AppIcon.appiconset")
    icon = icon.replace("ICON", sorted(f for f in os.listdir(folder) if f.endswith(".png"))[0])
    source = {
        "name": "Teamsheep", "identifier": "dev.teamsheep.source", "subtitle": "An unofficial TeamSpeak 6 client for iPhone",
        "description": "Test builds of Teamsheep, straight from its GitHub releases.",
        "iconURL": icon, "website": f"https://github.com/{REPO}", "tintColor": "#2580C3",
        "featuredApps": [app["CFBundleIdentifier"]],
        "apps": [{
            "name": app["CFBundleDisplayName"], "bundleIdentifier": app["CFBundleIdentifier"], "developerName": "chadillac3006",
            "subtitle": "Voice, chat and streams on TeamSpeak 6 servers",
            "localizedDescription": "An unofficial TeamSpeak 6 client for iPhone: voice, chat, and watching and sharing screens and cameras. A port of PocketTS "
                                    "for Android, free software under the GPL-3.0.\n\nTest builds. If the installer asks about app extensions, keep them: screen "
                                    "sharing and the lock screen buttons are two of them.",
            "iconURL": icon, "tintColor": "#2580C3", "category": "social",
            "screenshots": [f"{RAW}/main/docs/screenshots/{n}.png" for n in SHOTS],
            "versions": versions[:KEEP],
            "appPermissions": {"entitlements": [], "privacy": privacy},
        }],
        "news": [],
    }
    with open(out, "w", encoding="utf-8") as f:
        json.dump(source, f, ensure_ascii=False, indent=2)
        f.write("\n")
    print(f"{now['marketingVersion']}: version {now['version']} build {now['buildVersion']}, {len(privacy)} permissions, {len(source['apps'][0]['versions'])} versions")


main()
