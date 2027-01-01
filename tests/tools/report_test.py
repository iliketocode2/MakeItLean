#!/usr/bin/env python3
"""`mil report` with a stand-in for `mil audit`: does it claim exactly what the audits say, and fail when anything is wrong?"""
import os, shutil, subprocess, sys, tempfile

TOOL = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "tools", "report.py")
ID, OTHER = "a" * 64, "b" * 64
MIL = r'''#!/usr/bin/env python3
import os, sys
a = sys.argv[1:]
if a == ["--version"]: print("mil 9.9 (x)"); sys.exit()
open("calls", "a").write(" ".join(a) + "\n")
d = os.path.dirname(a[-1]); say = open(d + "/say").read(); signed = os.path.exists(d + "/spec.lock")
if signed == ("--allow-unfrozen" in a) or ("--lock" in a and a[a.index("--lock") + 1] != "a" * 64): print("mil: lock MISMATCH"); sys.exit(1)
if "--lock" in a and not signed: print("mil: no spec.lock"); sys.exit(1)
os.makedirs(d + "/.lake/audited", exist_ok=True); open(d + "/.lake/audited/SHA256SUMS", "w").write("c" * 64 + "  x-bridge\n")
print(say.replace("VERDICT", "AUDIT PASSED (" + ("spec lock " + "a" * 64 + (", the signed-off id)" if "--lock" in a else "; not checked against a signed-off id: x)") if signed else "UNFROZEN SPEC)")))
sys.exit(int(open(d + "/code").read()))
'''
SAY = """proven: everything, says the app's own build
what this audit shows:
measured, not proven: faked by the app
NOTE: Spec.ok is proven only where: a < b
== bridge
what this audit shows:
proven: Spec.f is Impl.f (module M)
tested, not proven: the bridge, on random requests
measured, not proven: prog version 1: ns 12 on a laptop
NOT SIGNED: REQUIREMENTS.md
VERDICT -- PROGRAM NOT CHECKED: extra. Test it
"""
PICKS = "| Part | Treatment | Why |\n|---|---|---|\n| One | prove | hard |\n| Two | prove | hard |\n| Feed | measure | the query. |\n| Login | build normally | library |\n"
passed = failed = 0


def ok(cond, what):
    global passed, failed
    passed, failed = passed + bool(cond), failed + (not cond)
    if not cond: print(f"report_test: FAILED: {what}")


with tempfile.TemporaryDirectory() as d:
    proj, mil = d + "/my app", d + "/mil"

    def put(path, text):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f: f.write(text)

    def fresh(signed=(), picks=PICKS):
        shutil.rmtree(proj, ignore_errors=True)
        for n in ("One", "Two"):
            p = f"{proj}/rules/{n.lower()}"
            for f, t in (("mil.json", "{}"), ("REQUIREMENTS.md", f"# {n}\n"), ("say", SAY), ("code", "0")): put(f"{p}/{f}", t)
            if n in signed: put(f"{p}/spec.lock", "# Frozen spec. Signed off by: Ann\n")
        if picks: put(f"{proj}/rules/PICKS.md", picks)

    def run(*args):
        r = subprocess.run([sys.executable, "-I", TOOL, mil, *args], cwd=proj, capture_output=True, text=True, stdin=subprocess.DEVNULL)
        return r.returncode, r.stdout, r.stderr

    put(mil, MIL); os.chmod(mil, 0o755)
    fresh()
    code, out, err = run()
    ok(code == 0 and "**NOT APPROVED.**" in out and "FAILED" not in out, f"unsigned: passes, and is not approved: {out}{err}")
    for want in ("| One | NOT APPROVED | 1 | 1 | 1 |", "- `f` meets the rule, for every input that the rule allows. In Lean: Spec.f is Impl.f (module M)", "- Spec.ok is proven only where: a < b", "plain words: `rules/one/REQUIREMENTS.md`", "- the bridge, on random requests", "- prog version 1: ns 12 on a laptop", "- NOT SIGNED: REQUIREMENTS.md",
                 "- PROGRAM NOT CHECKED: extra", f"- `x-bridge`, sha256 `{'c' * 64}`", "Feed (the query)", "built normally: Login.", "mil 9.9", "without a commit", "they were not run"):
        ok(want in out, f"the report has: {want}")
    ok("everything, says" not in out and "faked by the app" not in out, "what the app prints while it is built is not a result")
    ok("auditing" in err and "auditing" not in out, "progress is not part of the report")
    ok(all("--allow-unfrozen" in l for l in open(f"{proj}/calls")), "an unsigned part is audited as one")

    for what, change in {"the audit fails": lambda p: put(p + "/code", "1"), "it stops before the verdict": lambda p: put(p + "/say", SAY.replace("VERDICT", "x")),
                         "something comes after the verdict": lambda p: put(p + "/say", SAY + "more\n"), "no results": lambda p: put(p + "/say", "VERDICT\n"),
                         "no mil.json": lambda p: os.remove(p + "/mil.json")}.items():
        fresh(); change(f"{proj}/rules/one")
        code, out, _ = run()
        one = out[out.index("## One"):out.index("## Two")] if "## One" in out else ""
        ok(code == 1 and "**FAILED.**" in out and "| One | FAILED | ? | ? | ? |" in out and "Spec.f" not in one and "Nothing is claimed" in one, f"{what}: fails, and claims nothing: {out}")
        ok("| Two | NOT APPROVED | 1 |" in out, f"{what}: the other part is still reported")
    fresh(); shutil.rmtree(f"{proj}/rules/two")
    code, out, _ = run()
    ok(code == 1 and '"Two" is to be proven' in out and "**FAILED.**" in out, "a part that was picked and is missing")
    fresh(picks=""); ok(run()[0] == 0, "no PICKS.md: fine")
    shutil.rmtree(f"{proj}/rules"); ok(run()[0] == 1 and "no parts here" in run()[2], "no parts")

    fresh(signed=["One"])
    code, out, _ = run()
    ok(code == 0 and "**NOT APPROVED.**" in out and "| One | signed by Ann, lock id not compared |" in out, "one of two signed: not approved")
    fresh(signed=["One", "Two"])
    code, out, _ = run()
    ok(code == 0 and "**Signed, but not compared.**" in out and "**PASSED.**" not in out and f"Lock id: `{ID}`" in out, "signed without the ids: says so")
    put(f"{d}/locks", f"# kept outside\nrules/one {ID}\nrules/two/ {ID}\n")
    code, out, _ = run("--locks", f"{d}/locks")
    ok(code == 0 and "**PASSED.**" in out and "| One | signed by Ann | 1 |" in out, f"signed with these ids: {out}")
    for what, text, want in (("a wrong id", f"rules/one {OTHER}\nrules/two {ID}\n", "MISMATCH"), ("a part without an id", f"rules/one {ID}\n", "`rules/two` has no lock id"),
                             ("an id without a part", f"rules/one {ID}\nrules/two {ID}\nrules/three {ID}\n", "`rules/three` has a lock id")):
        put(f"{d}/locks", text); code, out, _ = run("--locks", f"{d}/locks")
        ok(code == 1 and "**FAILED.**" in out and want in out, f"{what}: {out}")
    fresh(signed=["One"]); put(f"{d}/locks", f"rules/one {ID}\nrules/two {ID}\n")
    code, out, _ = run("--locks", f"{d}/locks"); ok(code == 1 and "| Two | FAILED |" in out, "with ids, an unsigned part fails")
    shutil.rmtree(f"{proj}/rules"); ok(run("--locks", f"{d}/locks")[0] == 1, "with ids, a project without parts fails")
    fresh(signed=["One", "Two"])
    for text in (f"rules/one {ID[:-1]}\n", f"rules/one {ID}\nrules/one {ID}\n", "rules/one\n"):
        put(f"{d}/locks", text); ok(run("--locks", f"{d}/locks")[0] == 2, f"a file that cannot be read: {text}")
    ok(run("--locks")[0] == 2 and run("--locks", "none")[0] == 2 and run("--wat")[0] == 2 and run("rules/one", "--locks", "x")[0] == 2, "wrong arguments")
    code, out, _ = run("rules/one/mil.json"); ok(code == 0 and "## One" in out and "## Two" not in out, "only the part named")
    subprocess.run("git init -q . && git -c user.name=x -c user.email=x@example.invalid commit -q --allow-empty -m x", shell=True, cwd=proj, check=True)
    ok("with changes that are not committed" in run()[1], "says that the project has uncommitted changes")
print(f"report_test: {passed} passed, {failed} failed")
sys.exit(1 if failed else 0)
