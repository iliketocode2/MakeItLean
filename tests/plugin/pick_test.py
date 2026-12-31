#!/usr/bin/env python3
"""tests/plugin/pick_test.py: does a `rules/PICKS.md` that the skill `pick` wrote have the form that later steps read, and
did it pick what the brief's `expected.json` says?

    pick_test.py <brief> <PICKS.md>     check one result (an agent wrote it: this script starts none)
    pick_test.py                        check this script itself, on small examples (what `tests/all.sh` runs)
"""
import json, os, re, sys

HERE = os.path.dirname(os.path.realpath(__file__))
FIELDS = ("Folder", "Template", "Input", "Answer", "Rule", "The app must")


def problems(text, want):
    out, rows = [], [[c.strip().strip("*`") for c in l.strip().strip("|").split("|")] for l in text.split("\n") if re.match(r"\|(?! *-)", l.strip())]
    if not rows or rows[0] != ["Part", "Treatment", "Why"]: return ["no table with the columns Part, Treatment and Why"]
    parts = {}
    for r in rows[1:]:
        if len(r) != 3 or r[1] not in ("prove", "measure", "build normally") or not r[2]: out.append(f"not a row of the table: {r}"); continue
        if r[0] in parts: out.append(f"listed twice: {r[0]}")
        parts[r[0]] = r[1]
    prove = [p for p, t in parts.items() if t == "prove"]
    if len(prove) > want["most"]: out.append(f"{len(prove)} parts to prove, at most {want['most']} expected: {prove}")
    if len(parts) < 6: out.append(f"only {len(parts)} parts: the table must have the whole plan")
    for w in want["prove"]:
        if not any(re.search(w, p, re.I) for p in prove): out.append(f"nothing to prove matches {w!r}: {prove}")
    for p in prove:
        if not any(re.search(w, p, re.I) for w in want["prove"] + want["may"]): out.append(f"not worth proving: {p}")
    for w in want.get("measure", []):
        if not any(t == "measure" and re.search(w, p, re.I) for p, t in parts.items()): out.append(f"nothing to measure matches {w!r}")
    sections = {re.sub(r"[*`]", "", s.split("\n", 1)[0]).strip(): s for s in re.split(r"^## ", text, flags=re.M)[1:]}
    other = sections.pop("Other assumptions", None)
    if other is not None and not re.search(r"^- \S", other, re.M): out.append("Other assumptions: nothing listed")
    if sorted(sections) != sorted(prove): out.append(f"sections {sorted(sections)}, but to prove are {sorted(prove)}")
    for name, s in sections.items():
        for f in FIELDS:
            if not re.search(rf"^- \*\*{f}:\*\*(?: *\S|\n  +(?:-|\d+\.) \S)", s, re.M): out.append(f"{name}: no {f}")
        if not re.search(r"^- \*\*Folder:\*\* `rules/[a-z0-9-]+/?`", s, re.M): out.append(f"{name}: Folder is not `rules/<short-name>`")
        if not re.search(r"^- \*\*Template:\*\* `--(pure|lib|fast)`", s, re.M): out.append(f"{name}: Template is not --pure, --lib or --fast")
        examples = s.partition("**Examples**")[2].partition("**Assumptions**")[0]
        n = len(re.findall(r"^\d+\. .*(?:→|->)", examples, re.M))
        if n < 5: out.append(f"{name}: {n} examples, at least 5 expected")
        if not re.search(r"^- \S", s.partition("**Assumptions**")[2], re.M): out.append(f"{name}: no assumptions")
    return out


def expected(brief): return json.load(open(os.path.join(HERE, "briefs", brief, "expected.json"), encoding="utf-8"))


def itself():
    rows = lambda *prove: "# What is worth proving\n\n| Part | Treatment | Why |\n|---|---|---|\n" + "".join(f"| {p} | prove | x |\n" for p in prove) + "".join(f"| part {i} | build normally | x |\n" for i in range(6)) + "| Home page photos | measure | x |\n"
    section = lambda p, n=5: f"\n## {p}\n- **Folder:** `rules/x`\n- **Template:** `--pure`\n" + "".join(f"- **{f}:** x\n" for f in FIELDS[2:]) + "\n**Examples**\n" + "".join(f"{i + 1}. 1 → 2, because\n" for i in range(n)) + "\n**Assumptions**\n- x\n"
    see, table = "Who may see a post", "League table"
    cases = [("bakery", rows(), None), ("bakery", rows() + "\n## Other assumptions\n- x\n", None), ("soccer", rows(see, table) + section(see) + section(table), None),
             ("bakery", rows("Open now") + section("Open now"), "at most 0"), ("soccer", rows(table) + section(table), "nothing to prove matches"),
             ("soccer", rows(see, table, "Password reset") + section(see) + section(table) + section("Password reset"), "not worth proving: Password reset"),
             ("soccer", rows(see, table) + section(see) + section(table, 4), "4 examples"), ("soccer", rows(see, table) + section(see), "sections"),
             ("soccer", rows(see, table) + section(see).replace("Input:** x", "Input:**\n  - `a`: yes or no") + section(table), None),
             ("soccer", rows(see, table) + section(see).replace("Input:** x", "Input:**") + section(table), "no Input"),
             ("soccer", rows(see, table) + section(see).replace("Rule:** x", "Rule:**\n  1. yes") + section(table), None),
             ("bakery", "Nothing.", "no table"), ("bakery", rows().replace("| measure |", "| later |"), "not a row")]
    bad = 0
    for brief, text, want in cases:
        got = problems(text, expected(brief)); ok = not got if want is None else any(want in g for g in got)
        if not ok: bad += 1; print(f"FAILED: wanted {want}, got {got}")
    print(f"pick_test: {len(cases) - bad} of {len(cases)} as expected"); return bad


if len(sys.argv) == 1: sys.exit(itself() > 0)
got = problems(open(sys.argv[2], encoding="utf-8").read(), expected(sys.argv[1]))
for g in got: print("PROBLEM:", g)
print(f"{sys.argv[1]}: " + (f"{len(got)} problems" if got else "as expected")); sys.exit(bool(got))
