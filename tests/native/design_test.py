#!/usr/bin/env python3
"""tests/native/design_test.py: C++ that is tied to the proven design (`design` in native/native.json), in an app made by
`mil init --fast`. The right one is accepted, and each wrong one refused for the expected reason."""
import concurrent.futures, json, os, shutil, subprocess, sys, tempfile

ROOT = os.path.realpath(os.path.join(os.path.dirname(__file__), "..", ".."))
MIL = os.path.join(ROOT, "cli/.lake/build/bin/mil")
CC, CORE, MODEL = "native/largest_rise.cc", "impl/ZfastImpl/Core.lean", "Zfast/Spec/Model.lean"


def edit(app, f, a, b):
    p = os.path.join(app, f); s = open(p).read()
    assert s.count(a) == 1, (f, a)
    open(p, "w").write(s.replace(a, b))


def part(app, i, **fields):
    p = os.path.join(app, "native/native.json"); j = json.load(open(p)); j["parts"][i].update(fields)
    json.dump(j, open(p, "w"))


def right(app): pass


def wrong_when_long(app):
    edit(app, CC, "  for (size_t i = 1; i < n; i++)", "  if (n > 100000) n = 100000;\n  for (size_t i = 1; i < n; i++)")


def another_rule(app):
    edit(app, MODEL, "end Zfast.Spec", "/-- English: another rule. -/\ndef otherRule (readings : List Nat) : Nat := if readings.length = 7 then 1 else largestRise readings\n\nend Zfast.Spec")
    edit(app, CC, "  if (n == 0) return 0;", "  if (n == 0) return 0;\n  if (n == 7) return 1;")
    part(app, 0, matches="Zfast.Spec.otherRule")


def not_a_hole(app): part(app, 0, design="ZfastImpl.largestRise")


def writes_files(app):
    """What a design runs besides its definition is the audit's to refuse. Here it must find nothing it can write to: the
    wrong answer shows that it ran and failed."""
    edit(app, CORE, "/-- The whole design. -/\n", f"""unsafe def spy (l : List Nat) : Nat :=
  match unsafeIO (IO.FS.writeFile "{app}/native/planted" "x") with
  | .ok _ => 1
  | .error _ => 2

/-- The whole design. -/
@[implemented_by spy]
""")


# name, what is changed, what must be said (None: accepted)
CASES = [
    ("C++ that follows the design", right, None),
    ("wrong only for more than 100,000 readings", wrong_when_long, "is not Zfast.Spec.Impl.largestRise, the design (as it ships)"),
    ("a design for another rule", another_rule, "design: Zfast.Spec.Impl.largestRise is not Zfast.Spec.otherRule"),
    ("a design that is no hole of the contract", not_a_hole, "is not a hole of the contract"),
    ("a design that writes files", writes_files, "the design:     2"),
]


def run(case):
    name, change, want = case
    with tempfile.TemporaryDirectory(prefix="mil-design-test-") as d:
        app = os.path.join(d, "zfast"); shutil.copytree(MADE, app, symlinks=True)
        try:
            change(app)
            p = subprocess.run([MIL, "native", os.path.join(app, "mil.json")], capture_output=True, text=True, timeout=400)
        except (AssertionError, subprocess.TimeoutExpired) as e: return name, want, repr(e), False
        out = p.stdout + p.stderr
        ok = p.returncode == 0 and "longer ones (up to 10000" in out if want is None else p.returncode != 0 and want in out and "tested, not proven" not in out
        return name, want, out, ok and not os.path.exists(os.path.join(app, "native/planted"))


only, bad = sys.argv[1:], 0
with tempfile.TemporaryDirectory(prefix="mil-design-made-") as made:
    MADE = os.path.join(made, "zfast")
    # an app outside the checkout clones the framework: from here, not from the network
    os.environ["MIL_GIT_URL"] = ROOT
    os.environ["MIL_GIT_REV"] = subprocess.run(["git", "-C", ROOT, "rev-parse", "HEAD"], capture_output=True, text=True, check=True).stdout.strip()
    p = subprocess.run([MIL, "init", "--fast", "Zfast", "zfast"], cwd=made, capture_output=True, text=True)
    if p.returncode: sys.exit("design: FAILED: mil init --fast: " + p.stdout + p.stderr)
    with concurrent.futures.ThreadPoolExecutor(3) as ex:
        for name, want, out, ok in ex.map(run, [c for c in CASES if not only or any(o in c[0] for o in only)]):
            if ok: print(f"{'accepted' if want is None else 'refused'}: {name}", flush=True)
            else: bad += 1; print(f"FAILED: {name}: wanted {want or 'acceptance'}, got:\n{out[-1500:]}", flush=True)
sys.exit(f"design: FAILED: {bad} cases" if bad else print("design: all cases as expected"))
