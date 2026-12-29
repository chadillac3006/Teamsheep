#!/usr/bin/env python3
"""Every text the app shows through tr() and its helpers has a translation. Russian stands for all languages: its words
never look like the English ones, and make-languages.py gives every language the same texts. Run by the ci workflow."""
import glob, json, os, re, sys

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
SAME_EVERYWHERE = {"Teamsheep", "Ping", "P2P", "Opus Voice", "Opus Music", "PocketTS", "AFK", "OK"}
TEXT = r'"((?:[^"\\]|\\.)*)"'
HELPERS = r'(?:\btr|Tr\.upper|Tr\.said|\bheading|\bcheck|\badminButton|\btile|\bblock|\bbox|\bchip|\btabButton|\bsmall)\('

table = json.load(open(os.path.join(HERE, "App/Sources/Languages/lang-ru.json"), encoding="utf-8"))
missing = []
for path in sorted(glob.glob(os.path.join(HERE, "App/Sources/*.swift"))):
    for n, line in enumerate(open(path, encoding="utf-8"), 1):
        if line.strip().startswith("//"):
            continue
        for call in re.finditer(HELPERS, line):
            # The call's first argument, up to its closing bracket or comma: a text, or a choice between two
            rest, depth, end, quoted = line[call.end():], 0, 0, False
            for end, c in enumerate(rest):
                if c == '"' and rest[end - 1:end] != "\\":
                    quoted = not quoted
                if quoted:
                    continue
                depth += c in "([{"
                depth -= c in ")]}"
                if depth < 0 or (c == "," and depth == 0):
                    break
            first = rest[:end + 1]
            for m in re.finditer(TEXT, first):
                # Texts joined to others (": " + name) are shown as they are; what counts is a text alone or in a choice
                before = re.sub(TEXT, "", first[:m.start()]).rstrip()
                if before and before[-1] not in "?:":
                    continue
                t = m.group(1)
                t = t.replace('\\"', '"').replace("\\n", "\n")
                if "\\(" in t or not re.search(r"[A-Za-z]{2}", t) or t in SAME_EVERYWHERE or t in table:
                    continue
                if " " not in t and not t[0].isupper():
                    continue        # a symbol's name
                missing.append(f"{os.path.basename(path)}:{n}: {t!r}")
print("\n".join(missing) or "every text has a translation")
sys.exit(1 if missing else 0)
