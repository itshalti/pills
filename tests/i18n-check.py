#!/usr/bin/env python3
"""Every translation must have exactly en.json's keys and the same {placeholders} per key.
Run: python3 tests/i18n-check.py   (exit 1 on any mismatch)"""
import json, re, sys
from pathlib import Path

DIR = Path(__file__).resolve().parent.parent / "pill-tracker" / "translations"
PH = re.compile(r"\{(\w+)\}")


def flat(tree, prefix=""):
    out = {}
    for k, v in tree.items():
        if isinstance(v, dict):
            out.update(flat(v, f"{prefix}{k}."))
        else:
            out[prefix + k] = v
    return out


base = flat(json.loads((DIR / "en.json").read_text(encoding="utf-8")))
bad = 0
files = sorted(DIR.glob("*.json"))
for f in files:
    tr = flat(json.loads(f.read_text(encoding="utf-8")))
    problems = [f"missing {k}" for k in base.keys() - tr.keys()]
    problems += [f"extra {k}" for k in tr.keys() - base.keys()]
    problems += [f"placeholders differ in {k}" for k in base.keys() & tr.keys()
                 if set(PH.findall(base[k])) != set(PH.findall(str(tr[k])))]
    problems += [f"empty {k}" for k, v in tr.items() if not str(v).strip()]
    if problems:
        bad += 1
        print(f"FAIL {f.name}: " + "; ".join(sorted(problems)))
print(f"{len(files) - bad}/{len(files)} translation files OK")
sys.exit(1 if bad else 0)
