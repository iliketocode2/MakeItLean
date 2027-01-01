#!/usr/bin/env python3
"""`mil-review`: does the page say what was checked, and can only the rule that it shows be signed?

`mil` is a stand-in here, so that this takes seconds: `review` writes a hash of the rule, `audit` leaves a program behind, and
`freeze` writes a lock. `tests/all.sh` also runs `mil-review` once with the real ones.

    python3 -I tests/plugin/review_test.py      (exit 0 when every case passes)
"""
import os, re, shutil, subprocess, sys, tempfile

ROOT = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
TOOL = os.path.join(ROOT, "plugin", "bin", "mil-review")
passed, failed = 0, 0
MIL = r'''#!/usr/bin/env python3
import hashlib, os, re, sys
a = [x for x in sys.argv[1:] if x not in ("--verbose", "--allow-unfrozen")]
d = os.path.dirname(a[1]); h = hashlib.sha256((open(d + "/REQUIREMENTS.md").read() + open(d + "/Model.lean").read()).encode()).hexdigest()
open("calls", "a").write(" ".join(sys.argv[1:]) + "\n")
if a[0] == "review": open(d + "/SPEC_REVIEW.md", "w").write("long\n" * 300 + f"Shows the spec with hash {h}. `mil freeze` refuses any other.\n")
if a[0] == "audit":
    if "sorry" in open(d + "/Model.lean").read(): print("mil: the proof has a hole"); sys.exit(1)
    if os.path.exists(d + "/spec.lock") == ("--allow-unfrozen" in sys.argv): print("mil: wrong flag"); sys.exit(1)
    os.makedirs(d + "/.lake/audited", exist_ok=True); p = d + "/.lake/audited/x-bridge"
    open(p, "w").write("""#!/usr/bin/env python3
import json, sys
for l in sys.stdin:
    r = json.loads(l); a, b = r.get("a"), r.get("b")
    print(json.dumps({"id": r["id"], **({"ok": a < b} if type(a) is int and type(b) is int else {"error": "no"})}))
"""); os.chmod(p, 0o755)
    print("bridge test: PASSED (1 functions, 5 worked examples, 9 requests refused; 20000 random requests, all right)\nAUDIT PASSED (x)")
if a[0] == "freeze":
    if h not in open(d + "/SPEC_REVIEW.md").read(): sys.exit(1)
    open(d + "/spec.lock", "w").write(f"# Frozen spec. Signed off by: {a[2]}\n"); print("Spec lock id: " + h)
'''
GOOD = """# May delete

## The rule
Yes if a is less than b.

## Worked examples
| Situation | Request | Answer |
|---|---|---|
| less \\| smaller | `{"fn": "f", "a": 1, "b": 2}` | `true` |
| a tie | `{"fn": "f", "a": 2, "b": 2}` | `false` |
| more | `{"fn": "f", "a": 3, "b": 2}` | `false` |
| zero | `{"fn": "f", "a": 0, "b": 1}` | `true` |
| a word | `{"fn": "f", "a": "|", "b": 1}` | `refused` |

## Assumptions
- A tie is a no.
- Second.

## The app must
- Obey.

## Details
- a and b are whole numbers.
"""


def ok(cond, what):
    global passed, failed
    passed, failed = passed + bool(cond), failed + (not cond)
    if not cond:
        print(f"FAIL {what}")


def main():
    base = tempfile.mkdtemp(prefix="review-test-")
    home, proj = os.path.join(base, "home"), os.path.join(base, "my app")

    def put(path, text, mode=0o644):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(text)
        os.chmod(path, mode)

    def run(*args):
        r = subprocess.run([TOOL, *args], cwd=proj, capture_output=True, text=True, stdin=subprocess.DEVNULL,
                           env={"PATH": "/usr/bin:/bin", "HOME": base, "MIL_HOME": home})
        return r.returncode, r.stdout + r.stderr

    def shown():
        with open(f"{proj}/rules/REVIEW.md") as f:
            return f.read()

    def fresh(req=GOOD, model="-- rule\n"):
        shutil.rmtree(proj, ignore_errors=True)
        for part in ("one", "two"):
            put(f"{proj}/rules/{part}/mil.json", "{}")
            put(f"{proj}/rules/{part}/Model.lean", "-- rule\n")
            put(f"{proj}/rules/{part}/REQUIREMENTS.md", GOOD.replace("May delete", "Part two") if part == "two" else req)
        put(f"{proj}/rules/one/Model.lean", model)

    try:
        put(f"{home}/lean/MakeItLean/Gates.lean", "")
        put(f"{home}/cli/.lake/build/bin/mil", MIL, 0o755)
        os.makedirs(proj)
        code, out = run()
        ok(code == 1 and "main folder" in out, "no parts: says where to run it")
        ok(run("--form")[1].count("\n## ") == 6, "the form has the sections that the page reads")
        ok(run("--sign")[0] == 2 and run("wat")[0] == 2, "wrong arguments are refused")

        fresh()
        put(f"{proj}/rules/PICKS.md", "# x\n| Part | Treatment | Why |\n|---|---|---|\n| May delete | prove | hard |\n| Feed | measure | the query |\n"
            "| Login | build normally | library |\n\n## Other assumptions\n- Posts stay forever.\n")
        code, out = run()
        text = shown()
        ok(code == 0 and "the user has not signed" in out, f"all well, unsigned: {out}")
        for want in ("Made on 20", "**NOT APPROVED.**", "| May delete | NOT APPROVED | 2 |", "Yes if a is less than b.", "- A tie is a no.", "20,000 random",
                     "less \\| smaller", "| 5 | a word | `refused` |", "and 1 technical details", "- May delete (prove): hard", "- Feed (measure): the query", "app's own tests:** Login.",
                     "Posts stay forever.", "gave this answer", "--sign"):
            ok(want in text, f"the page has: {want}")
        ok("**Problem" not in text and text.count("\n") < 130, "no problems, and short")
        ok('"fn"' not in text, "no raw requests on the page")

        put(f"{proj}/rules/PICKS.md", "| Part | Treatment | Why |\n|---|---|---|\n| may delete | prove | hard |\n| Ranking | prove | hard |\n")
        code, out = run()
        ok(code == 1 and '"Ranking" is to be proven' in out and "may delete" not in out and "| Ranking | NOT READY" in shown() and "--sign" not in shown(), f"a picked part that is missing: {out}")

        # a page that promises something the program does not do
        for old, new, why in [("| a tie | `{\"fn\": \"f\", \"a\": 2, \"b\": 2}` | `false` |", "| a tie | `{\"fn\": \"f\", \"a\": 2, \"b\": 2}` | `true` |", "example 2"),
                              ("| `true` |\n| a tie", "| `1` |\n| a tie", "example 1: the page says 1"),
                              ("`refused`", "`true`", "example 5"), ("| `false` |\n| more", "| `refused` |\n| more", "example 2 should be refused"),
                              ("`{\"fn\": \"f\", \"a\": 0, \"b\": 1}`", "a is 0", "example 4 cannot be read"),
                              ("| zero | `{\"fn\": \"f\", \"a\": 0, \"b\": 1}` | `true` |\n", "", "at least five"),
                              ("## Assumptions\n- A tie is a no.\n- Second.\n", "", "nothing under \"Assumptions\""),
                              ("- Second.", "- [DECIDE] which?", "open question")]:
            assert GOOD.count(old) == 1, old
            fresh(GOOD.replace(old, new))
            code, out = run()
            ok(code == 1 and why in out and "**NOT READY.**" in shown() and "--sign" not in shown() and why in shown(), f"refused: {why}: {out}")
            ok(run("--sign", "Ann")[0] == 1 and not os.path.exists(f"{proj}/rules/two/spec.lock"), f"and not signed: {why}")
        fresh(model="sorry\n")
        code, out = run()
        ok(code == 1 and "the proof has a hole" in shown() and "**Proven:**" not in shown().split("## Part two")[0], "a part that fails its audit is not called proven")

        # signing
        fresh()
        ok("run mil-review first" in run("--sign", "Ann")[1], "nothing to sign without a page")
        run()
        put(f"{proj}/rules/one/Model.lean", "-- another rule\n")
        code, out = run("--sign", "Ann")
        ok(code == 1 and "changed after the page" in out, f"a rule that changed after the page is not signed: {out}")
        ok(not os.path.exists(f"{proj}/rules/two/spec.lock"), "and neither is the other part")
        run()
        code, out = run("--sign", "Ann", "rules/two/")
        ok(code == 0 and os.path.exists(f"{proj}/rules/two/spec.lock") and not os.path.exists(f"{proj}/rules/one/spec.lock"), "signs only the part named")
        ok(re.search(r"rules/two: signed by Ann\..*\n  rules/two [0-9a-f]{64}", out), "prints the lock id")
        ok(run()[0] == 0 and "| Part two | signed by Ann | 2 |" in shown() and "**NOT APPROVED.**" in shown(), "one of two signed: not approved")
        ok(run("--sign", "Ann")[0] == 0 and run()[0] == 0 and "**Signed.**" in shown() and "--sign" not in shown(), "both signed")
        ok(run("--sign", "Ann")[0] == 1, "signing twice is refused")
        ok(run("--sign", "Ann", "rules/none")[0] == 1, "a folder that is no part")
    finally:
        shutil.rmtree(base, ignore_errors=True)
    print(f"review_test: {passed} passed, {failed} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
