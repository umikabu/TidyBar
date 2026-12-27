#!/usr/bin/env python3
"""Checks that every text in the source has an English entry, and writes the Turkish table from the keys."""
import glob, json, re, subprocess, sys

table = json.loads(subprocess.check_output(
    ["plutil", "-convert", "json", "-o", "-", "Resources/en.lproj/Localizable.strings"]))
INTERPOLATION = r'\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)'
CALLS = r'(Text|Button|Toggle|Picker|Section|Label|LabeledContent|Menu|TextField|L|DatePicker|Link|Stepper)\(\s*$'
used, missing = set(), []
for path in glob.glob("Sources/**/*.swift", recursive=True):
    code = re.sub(r"^\s*//.*$", "", open(path).read(), flags=re.M)
    code = re.sub(r'"\s*\n\s*\+ "', "", code)
    for m in re.finditer(r'"((?:' + INTERPOLATION + r'|[^"\\\n]|\\[^(])*)"', code):
        text = m[1]
        if not (re.search("[ğüşıöçĞÜŞİÖÇ]", text) or re.search(CALLS, code[: m.start()])):
            continue
        if "\\(" in text:
            text = text.replace("%", "%%")
            numeric = lambda e: "%lld" if re.search(r"count|index|Int\(|limit|rawValue", e[0]) else "%@"
            text = re.sub(INTERPOLATION, numeric, text)
        used.add(text)
        if text not in table:
            missing.append(f"{path}: {text}")
if missing:
    sys.exit("English missing:\n" + "\n".join(missing))
turkish = {key: key for key in table} | {"key.space": "Boşluk"}
with open("Resources/tr.lproj/Localizable.strings", "w") as out:
    out.write("/* Written by scripts/check-strings.py. */\n")
    for key, value in turkish.items():
        out.write(f"{json.dumps(key, ensure_ascii=False)} = {json.dumps(value, ensure_ascii=False)};\n")
print(f"{len(used)} texts, all in both languages; unused: {sorted(set(table) - used)}")
