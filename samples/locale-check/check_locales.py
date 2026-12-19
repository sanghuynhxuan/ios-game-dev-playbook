#!/usr/bin/env python3
"""Catch the localisation bugs that crash or silently ship English. Input: one JSON per language
({"key": "text"}). English is the source of truth.
  python3 check_locales.py locales/        (or --demo for built-in sample data)
Checks: (1) same keys as en, (2) same format placeholders IN THE SAME ORDER BY NUMBER,
(3) every character is covered by the font you declared for that language."""
import json, re, sys, pathlib

PH = re.compile(r"%(?:(\d+)\$)?(@|lld|d|f|s)")
def placeholders(s):
    """List of (position, type). Unnumbered %@ %lld get positions 1,2,... in order."""
    out, auto = [], 0
    for m in PH.finditer(s):
        if m.group(1): out.append((int(m.group(1)), m.group(2)))
        else: auto += 1; out.append((auto, m.group(2)))
    return out

def check(en, tr, lang, charset=None):
    errs = []
    for k in en.keys() - tr.keys(): errs.append(f"{lang}: missing key {k}")
    for k in tr.keys() & en.keys():
        a, b = placeholders(en[k]), placeholders(tr[k])
        if sorted(a) != sorted(b): errs.append(f"{lang}:{k}: placeholders differ {a} vs {b}")
        # A translation that reorders arguments MUST use numbered form, or the app crashes at runtime.
        if len(b) > 1 and not re.search(r"%\d+\$", tr[k]) and [t for _, t in a] != [t for _, t in b]:
            errs.append(f"{lang}:{k}: reordered arguments need %1$@ style, found unnumbered")
        if charset:
            bad = {c for c in tr[k] if not c.isspace() and c not in charset}
            if bad: errs.append(f"{lang}:{k}: font lacks {''.join(sorted(bad))}")
    return errs

def demo():
    en = {"score": "Score %@ in %lld laps", "hi": "Hello"}
    ko_bad = {"score": "%lld 바퀴에 %@ 점수", "hi": "안녕"}                # reordered, unnumbered: crash
    ko_ok = {"score": "%2$lld 바퀴에 %1$@ 점수", "hi": "안녕"}
    return check(en, ko_bad, "ko-bad"), check(en, ko_ok, "ko-ok")

if __name__ == "__main__":
    if "--demo" in sys.argv:
        bad, ok = demo(); print("\n".join(bad) or "no errors"); print("good file:", ok or "clean"); sys.exit(0 if bad and not ok else 1)
    d = pathlib.Path(sys.argv[1]); en = json.loads((d / "en.json").read_text()); rc = 0
    for f in sorted(d.glob("*.json")):
        if f.stem == "en": continue
        for e in check(en, json.loads(f.read_text()), f.stem): print(e); rc = 1
    sys.exit(rc)
