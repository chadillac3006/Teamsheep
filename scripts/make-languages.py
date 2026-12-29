#!/usr/bin/env python3
"""Makes App/Sources/Languages/lang-<code>.json from PocketTS's translations (GPL-3.0, see its TRANSLATIONS.md).

    scripts/make-languages.py path/to/pocketts

A text of Teamsheep's that reads exactly as one of PocketTS's gets PocketTS's translations, and so do the ones in SAME,
which mean the same in other words. The rest are Teamsheep's own: scripts/own-texts/en.txt has them in English, one per
line, and <code>.txt next to it the same lines in the other languages.
Run it again after changing texts or when PocketTS has new translations, and commit the result. With --missing it lists
the texts in the code that look like words for people and have no translation.
"""
import glob, json, os, re, sys
import xml.etree.ElementTree as ET

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
FOLDERS = {"fi": "fi", "de": "de", "es": "es", "fr": "fr", "it": "it", "pt": "pt", "pl": "pl", "tr": "tr",
           "zh-Hans": "b+zh+Hans", "ru": "ru", "uk": "uk", "cs": "cs", "ar": "ar", "fa": "fa"}


# Teamsheep's text: PocketTS's name for one that means the same, and what it is cut off at (a note after it).
SAME = {
    "Make the preview bigger": ("a11y_preview_bigger", None), "Make the preview small": ("a11y_preview_smaller", None),
    "Flashlight on": ("share_torch_on", "(（"), "Flashlight": ("share_torch_off", ":："), "Ring light": ("share_light_off", ":："),
    "Turn locked": ("share_turn_locked", "(（"), "Turn follows the phone": ("share_turn_follows", "(（"),
    "Name": ("identity_name", "(（"), "AI noise removal": ("capture_ai_noise", "(（"),
    "Stop whispering": ("a11y_whisper_stop", None), "Starting…": ("share_starting", None),
}


# The names of the buttons that iOS itself shows (Shortcuts, Control Center): it wants them as .strings files.
OUTSIDE = ["Microphone", "Sound", "Disconnect", "Not connected to the server."]
# What iOS says when the part that records the screen stops, and its questions for permission (as they are in project.yml).
RECORDER = ["Open Teamsheep first and tap Go live there.", "Sharing has stopped."]
QUESTIONS = dict(re.findall(r"^ +(NS\w+UsageDescription): (.+)$", open(os.path.join(HERE, "App/project.yml"), encoding="utf-8").read(), re.M))


def write(folder, code, name, rows):
    folder = os.path.join(HERE, "App", folder, code + ".lproj")
    os.makedirs(folder, exist_ok=True)
    with open(f"{folder}/{name}.strings", "w", encoding="utf-8") as out:
        for key, text in rows:
            out.write('"%s" = "%s";\n' % (key, text.replace('"', '\\"')))


def strings(code, table):
    write("Controls", code, "Localizable", [(t, table.get(t, t)) for t in OUTSIDE])
    write("Broadcast", code, "Localizable", [(t, table.get(t, t)) for t in RECORDER])
    write("Permissions", code, "InfoPlist", [(k, table.get(t, t)) for k, t in QUESTIONS.items()])


def cut(text, at):
    """[text] up to the first of the signs in [at], starting with a capital."""
    for sign in at or "":
        text = text.split(sign)[0]
    text = text.strip()
    return text[:1].upper() + text[1:]


def lines(code):
    return open(os.path.join(HERE, "scripts/own-texts", code + ".txt"), encoding="utf-8").read().rstrip("\n").split("\n")


def load(folder):
    out = {}
    for e in ET.parse(folder + "/strings.xml").getroot():
        if e.tag != "string":
            continue
        v = "".join(e.itertext()).strip()
        if len(v) > 1 and v.startswith('"') and v.endswith('"'):
            v = v[1:-1]
        v = v.replace("\\'", "'").replace('\\"', '"').replace("\\n", "\n").replace("\\@", "@")
        v = re.sub(r"%(\d)\$[sd]", r"%\1$@", v)      # Swift's String(format:), with every value given as text
        out[e.get("name")] = v.replace("PocketTS", "Teamsheep")
    return out


def main():
    res = os.path.join(sys.argv[1], "app/src/main/res/values")
    english = load(res)
    texts = set()
    for f in glob.glob(os.path.join(HERE, "App/Sources/*.swift")) + glob.glob(os.path.join(HERE, "App/Controls/*.swift")) + [os.path.join(HERE, "TSProto/Sources/TSProto/TsClient.swift")]:
        for m in re.findall(r'"((?:[^"\\]|\\.)*)"', open(f, encoding="utf-8").read()):
            texts.add(m.replace('\\"', '"').replace("\\n", "\n"))
    texts |= set(RECORDER) | set(QUESTIONS.values())
    names = {}
    for name, text in english.items():
        if text in texts and re.search(r"[A-Za-z]{2}", text):
            names.setdefault(text, name)
    own = lines("en")
    for text in own:
        if text not in texts:
            print("not in the code any more:", text)
    known = set()
    folder = os.path.join(HERE, "App/Sources/Languages")
    os.makedirs(folder, exist_ok=True)
    for code, android in FOLDERS.items():
        there = load(res + "-" + android)
        table = {text: there[name] for text, name in sorted(names.items()) if there.get(name)}
        table.update({text: cut(there[name], at) for text, (name, at) in SAME.items() if text in texts and there.get(name)})
        mine = lines(code) if os.path.exists(os.path.join(HERE, "scripts/own-texts", code + ".txt")) else []
        if mine and len(mine) != len(own):
            sys.exit(f"{code}.txt has {len(mine)} lines, en.txt {len(own)}")
        table.update({text: t for text, t in zip(own, mine) if text in texts})
        known |= set(table)
        strings(code, table)
        table = {text: t for text, t in table.items() if t != text and text not in RECORDER and text not in QUESTIONS.values()}
        with open(f"{folder}/lang-{code}.json", "w", encoding="utf-8") as out:
            json.dump(table, out, ensure_ascii=False, indent=0, sort_keys=True)
            out.write("\n")
        print(code, len(table))
    strings("en", {})
    if "--missing" in sys.argv:
        for text in sorted(texts - known):
            if (" " in text or re.match(r"^[A-Z][a-z]+[…:.!?]?$", text)) and "\\(" not in text and re.search(r"[A-Za-z]{2}", text):
                print("missing:", repr(text))


main()
