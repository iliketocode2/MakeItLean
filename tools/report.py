#!/usr/bin/env python3
"""One report for a whole project: audits every part in rules/ and says what is proven, tested, measured and not checked.

    mil report [--locks <file>] [<part's folder> …]        in the project's main folder; every rules/<part>/ by default

The report goes to standard output, as Markdown; progress goes to standard error. Every claim in it comes from a line of `mil audit`,
run just now. `--locks` names a file with a line `rules/<part> <lock id>` for each part, the ids that signing printed: use it for a
release. Exit 0: every audit passes, signed or not (with `--locks`: signed, with these ids). Exit 1: something fails. Exit 2: wrong
arguments."""
import glob, json, os, re, subprocess, sys, time

START = "what this audit shows:"  # `mil audit` prints it after everything that the app's own code could print
KINDS = {"proven: ": "Proven", "tested, not proven: ": "Tested, not proven", "measured, not proven: ": "Measured, not proven"}


def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f: return f.read()
    except OSError: return ""


def run(*cmd):
    r = subprocess.run(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    return r.returncode, r.stdout


def last_error(out):
    lines = [l.strip() for l in out.splitlines() if l.strip()]
    return ([l for l in lines if re.search(r"error|FAILED|MISMATCH|^mil: ", l)] or lines or ["no output"])[-1][:300]


def audit(mil, folder, lock):
    """What `mil audit` says about one part."""
    title = re.search(r"^# (.+)$", read(f"{folder}/REQUIREMENTS.md"), re.M)
    part = {"folder": folder, "name": title[1].strip() if title else folder, "problem": None, "signed": None, "programs": [], "unchecked": [],
            **{k: [] for k in KINDS.values()}}
    config, signed = f"{folder}/mil.json", os.path.exists(f"{folder}/spec.lock")
    if not os.path.exists(config):
        return {**part, "problem": "there is no mil.json in this folder, so nothing was audited"}
    how = ["--lock", lock] if lock else [] if signed else ["--allow-unfrozen"]
    code, out = run(mil, "--verbose", "audit", *how, config)
    log = f"{folder}/.lake/report.log"
    os.makedirs(os.path.dirname(log), exist_ok=True)
    with open(log, "w", encoding="utf-8") as f: f.write(out)
    lines = out.rstrip().split("\n")
    if code or not lines[-1].startswith("AUDIT PASSED") or START not in lines:
        return {**part, "problem": f"the audit fails: {last_error(out)} (all of it: {log})"}
    for l in lines[len(lines) - lines[::-1].index(START):-1]:
        kind = next((k for k in KINDS if l.startswith(k)), None)
        if kind == "proven: ": part["Proven"].append(re.sub(r"^(\S*?)([^.\s]+) is (.+)$", r"`\2` meets the rule, for every input that the rule allows. In Lean: \1\2 is \3", l[len(kind):]))
        elif kind: part[KINDS[kind]].append(l[len(kind):])
        else: part["unchecked"].append(l)
    part["only where"] = [l[6:] for l in dict.fromkeys(lines) if re.match(r"NOTE: \S+ is proven only where: ", l)]
    if m := re.search(r" -- (PROGRAM NOT CHECKED: .*)", lines[-1]): part["unchecked"].append(m[1])
    if m := re.match(r"AUDIT PASSED \(spec lock ([0-9a-f]{64})", lines[-1]):
        who = re.search(r"Signed off by: (.+)", read(f"{folder}/spec.lock"))
        part["signed"] = {"who": who[1].strip() if who else "?", "id": m[1], "compared": "the signed-off id)" in lines[-1]}
    part["programs"] = [l.split(None, 1)[::-1] for l in read(f"{folder}/.lake/audited/SHA256SUMS").splitlines()]
    return part


def picks():
    """The rows of rules/PICKS.md: {"prove": [(part, why)], "measure": …, "build normally": …}."""
    out = {"prove": [], "measure": [], "build normally": []}
    for l in read("rules/PICKS.md").split("\n"):
        row = [c.strip().strip("*`").replace("\\|", "|") for c in re.split(r"(?<!\\)\|", l.strip())[1:-1]]
        if len(row) == 3 and row[1] in out: out[row[1]].append((row[0], row[2]))
    return out


def state(p):
    if p["problem"]: return "FAILED"
    if not p["signed"]: return "NOT APPROVED"
    return f"signed by {p['signed']['who']}" + ("" if p["signed"]["compared"] else ", lock id not compared")


def report(parts, problems, chosen, version, commit):
    bad = problems or any(p["problem"] for p in parts)
    if bad: verdict = "**FAILED.** At least one check does not pass. Do not release this."
    elif not all(p["signed"] for p in parts): verdict = "**NOT APPROVED.** Every audit passes, but not every rule is signed. Do not treat this as ready to release."
    elif not all(p["signed"]["compared"] for p in parts):
        verdict = "**Signed, but not compared.** Every audit passes. Whether the signatures are yours shows only when the lock ids you kept are compared: `mil report --locks <file>`."
    else: verdict = "**PASSED.** Every audit passes, and every rule is signed with the lock id that you kept."
    out = ["# Project report", "", f"Made on {time.strftime('%Y-%m-%d at %H:%M')} with {version}, {commit}.", "", verdict, ""]
    if problems: out += [f"- **Problem:** {x}" for x in problems] + [""]
    out += ["| Part | State | Proven | Tested | Measured |", "|---|---|---|---|---|"]
    for p in parts:
        out.append(f"| {p['name'].replace('|', chr(92) + '|')} | {state(p)} | " + " | ".join("?" if p["problem"] else str(len(p[k]) or "none") for k in KINDS.values()) + " |")
    for p in parts:
        out += ["", f"## {p['name']}", "", f"`{p['folder']}`: **{state(p)}**"]
        if os.path.exists(f"{p['folder']}/REQUIREMENTS.md"): out[-1] += f". The rule in plain words: `{p['folder']}/REQUIREMENTS.md`"
        if p["problem"]:
            out += ["", f"- **Problem:** {p['problem']}", "", "Nothing is claimed about this part."]
            continue
        for k in KINDS.values():
            if p[k]: out += ["", f"**{k}**", ""] + [f"- {x}" for x in p[k]]
        if p["only where"]: out += ["", "**The inputs that the rule allows**", ""] + [f"- {x}" for x in p["only where"]]
        if p["unchecked"]: out += ["", "**Not checked**", ""] + [f"- {x}" for x in p["unchecked"]]
        if p["programs"]: out += ["", "**Programs to ship**, in " + f"`{p['folder']}/.lake/audited/`", ""] + [f"- `{n.strip()}`, sha256 `{h}`" for n, h in p["programs"]]
        if p["signed"]: out += ["", f"Lock id: `{p['signed']['id']}`"]
    out += ["", "## What this report did not check", "",
            "- **Whether each rule is what you meant.** Only a person can say that: read `rules/REVIEW.md` or the part's `REQUIREMENTS.md`.",
            "- **Whether the app calls the parts,** sends them the right data and obeys their answers. The app's own tests are for that; they were not run."]
    if chosen["measure"]: out.append("- **Speed outside the proven parts.** To be measured in the app: " + "; ".join(f"{n} ({w.rstrip('.')})" for n, w in chosen["measure"]) + ".")
    if chosen["build normally"]: out.append("- **The rest of the app,** built normally: " + "; ".join(n for n, _ in chosen["build normally"]) + ".")
    return "\n".join(out) + "\n"


def main(mil, args):
    locks = None
    if args[:1] == ["--locks"]:
        if len(args) < 2: print("mil report: --locks wants a file", file=sys.stderr); return 2
        try:
            with open(args[1], encoding="utf-8") as f: rows = [l.split() for l in f if l.strip() and not l.startswith("#")]
        except OSError as e: print(f"mil report: {e}", file=sys.stderr); return 2
        wrong = [" ".join(r) for r in rows if len(r) != 2 or not re.fullmatch(r"[0-9a-f]{64}", r[1])]
        locks = {os.path.normpath(r[0]): r[1] for r in rows if len(r) == 2}
        if wrong or len(locks) != len(rows):
            print(f"mil report: {args[1]}: each line is `rules/<part> <64-digit lock id>`, one for each part" + (f", not `{wrong[0]}`" if wrong else ""), file=sys.stderr); return 2
        args = args[2:]
    if any(a.startswith("-") for a in args): print(__doc__, file=sys.stderr); return 2
    chosen, problems = picks(), []
    folders = [os.path.normpath(os.path.dirname(a) if a.endswith("mil.json") else a) for a in args]
    if not folders:
        # every folder, also one whose mil.json is gone: a part must not disappear from the report
        folders = sorted(os.path.normpath(d) for d in glob.glob("rules/*/"))
        if not folders and not chosen["prove"] and not locks:
            print("mil report: no parts here: run it in the project's main folder, where rules/<part>/mil.json is", file=sys.stderr); return 1
        problems += [f"`{f}` has a lock id in the file, and is not here" for f in locks or {} if f not in folders]
    if locks is not None: problems += [f"`{f}` has no lock id in the file" for f in folders if f not in locks]
    code, version = run(mil, "--version")
    commit, dirty = run("git", "rev-parse", "--short", "HEAD"), run("git", "status", "--porcelain")[1].strip()
    commit = f"project commit {commit[1].strip()}" + (" with changes that are not committed" if dirty else "") if not commit[0] else "project without a commit"
    parts = []
    for f in dict.fromkeys(folders):
        print(f"mil report: {f}: auditing (a minute or more)", file=sys.stderr, flush=True)
        parts.append(audit(mil, f, (locks or {}).get(f)))
        print(f"mil report: {f}: {state(parts[-1])}", file=sys.stderr, flush=True)
    if not args:
        there = {p["name"].casefold() for p in parts}
        problems += [f"rules/PICKS.md says that \"{n}\" is to be proven, and no part has that name" for n, _ in chosen["prove"] if n.casefold() not in there]
    print(report(parts, problems, chosen, version.strip() if not code else "mil", commit), end="")
    return 1 if problems or any(p["problem"] for p in parts) else 0


if __name__ == "__main__": sys.exit(main(sys.argv[1], sys.argv[2:]))
