#!/usr/bin/env python3
"""Makes App/Sources/Languages/lang-<code>.json from PocketTS's translations (GPL-3.0, see its TRANSLATIONS.md).

    scripts/make-languages.py path/to/pocketts

A text of Teamsheep's that reads exactly as one of PocketTS's gets PocketTS's translations; the others stay English.
Run it again after changing texts or when PocketTS has new translations, and commit the result.
"""
import glob, json, os, re, sys
import xml.etree.ElementTree as ET

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
FOLDERS = {"fi": "fi", "de": "de", "es": "es", "fr": "fr", "it": "it", "pt": "pt", "pl": "pl", "tr": "tr",
           "zh-Hans": "b+zh+Hans", "ru": "ru", "uk": "uk", "cs": "cs", "ar": "ar", "fa": "fa"}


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
    for f in glob.glob(os.path.join(HERE, "App/Sources/*.swift")):
        for m in re.findall(r'"((?:[^"\\]|\\.)*)"', open(f, encoding="utf-8").read()):
            texts.add(m.replace('\\"', '"').replace("\\n", "\n"))
    names = {}
    for name, text in english.items():
        if text in texts and re.search(r"[A-Za-z]{2}", text):
            names.setdefault(text, name)
    folder = os.path.join(HERE, "App/Sources/Languages")
    os.makedirs(folder, exist_ok=True)
    for code, android in FOLDERS.items():
        there = load(res + "-" + android)
        table = {text: there[name] for text, name in sorted(names.items()) if there.get(name) and there[name] != text}
        with open(f"{folder}/lang-{code}.json", "w", encoding="utf-8") as out:
            json.dump(table, out, ensure_ascii=False, indent=0, sort_keys=True)
            out.write("\n")
        print(code, len(table), "of", len(names))


main()
