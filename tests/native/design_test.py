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


def body(app, new):
    """Another way to find the largest rise, which does not use `step`."""
    s = open(os.path.join(app, CC)).read()
    open(os.path.join(app, CC), "w").write(s[:s.index("  uint32_t lowest")] + new + "  return best;\n}\n")


def right(app): pass


def wrong_when_long(app):
    edit(app, CC, "  for (size_t i = 1; i < n; i++)", "  if (n > 100000) n = 100000;\n  for (size_t i = 1; i < n; i++)")


def every_pair(app):
    body(app, "  uint32_t best = 0;\n  for (size_t i = 0; i < n; i++)\n    for (size_t j = i + 1; j < n; j++)\n      if (readings[j] > readings[i] && readings[j] - readings[i] > best) best = readings[j] - readings[i];\n")


def ignores_its_step(app):
    body(app, "  uint32_t highest = readings[n - 1], best = 0;\n  for (size_t i = n; i-- > 0;) {\n    if (readings[i] > highest) highest = readings[i];\n    if (highest - readings[i] > best) best = highest - readings[i];\n  }\n")


HELPER = """
static inline uint32_t rise(uint32_t from, uint32_t to) { return to - from; }

static inline void step(uint32_t &lowest, uint32_t &best, uint32_t r) {
  if (r < lowest) lowest = r;
  else if (rise(lowest, r) > best) best = rise(lowest, r);
}
"""


def step_file(app, code):
    p = os.path.join(app, "native/step.hh"); s = open(p).read()
    open(p, "w").write(s[:s.index("static inline")] + code)


def shares_only_a_helper(app):
    step_file(app, HELPER); ignores_its_step(app)
    edit(app, CC, "if (highest - readings[i] > best) best = highest - readings[i];", "if (rise(readings[i], highest) > best) best = rise(readings[i], highest);")


def only_max_and_min(app):
    step_file(app, "#include <algorithm>\nstatic inline void step(uint32_t &lowest, uint32_t &best, uint32_t r) {\n  best = std::max(best, r - std::min(lowest, r));\n  lowest = std::min(lowest, r);\n}\n")


def the_whole_design(app): part(app, 1, matches="ZfastImpl.largestRise", args=["u32[]"], returns="u32")


def three_numbers(app):
    """That the test goes on to ask whether the program uses it shows that the state of three was compared and is right."""
    edit(app, CORE, "/-- What is remembered:", "def three (s : Nat × Nat × Nat) (r : Nat) : Nat × Nat × Nat := (r, max s.2.1 r, min s.2.2 r)\n\n/-- What is remembered:")
    edit(app, CORE, "  | r :: later => (later", "  | r :: later => let _ := three (0, 0, 0) 0; (later")
    s = open(os.path.join(app, "native/step.hh")).read()
    open(os.path.join(app, "native/step.hh"), "w").write(s + "\nstatic inline void three(uint32_t &last, uint32_t &top, uint32_t &low, uint32_t r) {\n  last = r;\n  if (r > top) top = r;\n  if (r < low) low = r;\n}\n")
    open(os.path.join(app, "native/rise_step.cc"), "w").write('#include "mil_native.h"\n#include "step.hh"\nsize_t rise_step(uint32_t a, uint32_t b, uint32_t c, uint32_t r, uint32_t *out, size_t) {\n  three(a, b, c, r);\n  out[0] = a;\n  out[1] = b;\n  out[2] = c;\n  return 3;\n}\n')
    part(app, 1, matches="ZfastImpl.three", args=["u32"] * 4, capacity=[0, 3])


def own_copy_of_the_step(app):
    """Only a helper is shared, and the step itself is where `mil` calls it: the verdict must not hide that."""
    shares_only_a_helper(app); step_file(app, HELPER[:HELPER.index("static inline void")])
    edit(app, "native/rise_step.cc", "  step(lowest, best, r);\n", "  if (r < lowest) lowest = r;\n  else if (rise(lowest, r) > best) best = rise(lowest, r);\n")


def a_check_that_is_never_reached(app):
    """Right for every state, but the program never has one with `lowest` and `best` that far up."""
    edit(app, "native/step.hh", "uint32_t r) {\n", "uint32_t r) {\n  if (best > UINT32_MAX - lowest) {\n    if (r < lowest) lowest = r;\n    return;\n  }\n")


def the_design_behind_two_names(app):
    edit(app, CORE, "/-- The whole design. -/\ndef largestRise :", "def core :")
    edit(app, CORE, "end ZfastImpl", "def mid (l : List Nat) : Nat := core l\n\ndef largestRise (l : List Nat) : Nat := mid l\n\nend ZfastImpl")
    edit(app, "impl/ZfastImpl/Proofs.lean", "simp only [ZfastImpl.largestRise, ", "simp only [ZfastImpl.largestRise, mid, core, ")
    part(app, 1, matches="ZfastImpl.core", args=["u32[]"], returns="u32")


def a_list_in_a_pair(app):
    edit(app, CORE, "/-- What is remembered:", "def push (s : List Nat × Nat) (r : Nat) : List Nat × Nat := (r :: s.1, s.2 + 1)\n\n/-- What is remembered:")
    edit(app, CORE, "  | r :: later => (later", "  | r :: later => let _ := push ([], 0) 0; (later")
    part(app, 1, matches="ZfastImpl.push", args=["u32[]", "u32", "u32"], capacity=[1, 2])


def wrong_step(app): edit(app, "native/rise_step.cc", "seen[1] = best;", "seen[1] = best > 3000000000u ? 0 : best;")


def unused_function(app):
    edit(app, CORE, "/-- The whole design. -/\n", "/-- Nothing uses this. -/\ndef other (seen : Nat × Nat) (r : Nat) : Nat × Nat := (min seen.1 r, max seen.2 (r - seen.1))\n\n/-- The whole design. -/\n")
    part(app, 1, matches="ZfastImpl.other")


def step_on_a_structure(app):
    edit(app, CORE, "/-- What is remembered:", "structure Seen where\n  low : Nat\n\ndef wrap (s : Seen) (r : Nat) : Seen := ⟨min s.low r⟩\n\n/-- What is remembered:")
    edit(app, CORE, "  | r :: later => (later", "  | r :: later => let _ := wrap ⟨0⟩ 0; (later")
    part(app, 1, matches="ZfastImpl.wrap", args=["u32", "u32"], returns="u32")


def step_with_a_condition(app): part(app, 1, when="Zfast.Spec.ok")


def another_rule(app):
    edit(app, MODEL, "end Zfast.Spec", "/-- English: another rule. -/\ndef otherRule (readings : List Nat) : Nat := if readings.length = 7 then 1 else largestRise readings\n\nend Zfast.Spec")
    edit(app, CC, "  if (n == 0) return 0;", "  if (n == 0) return 0;\n  if (n == 7) return 1;")
    part(app, 0, matches="Zfast.Spec.otherRule")


def short_copy_of_a_number(app):
    """Right unless the number is above 65535 and still within the array: only a number near the length of a long one is."""
    edit(app, MODEL, "end Zfast.Spec", "/-- English: how many readings come after the first `k`. -/\ndef after (k : Nat) (readings : List Nat) : Nat := (readings.drop k).length\n\nend Zfast.Spec")
    with open(os.path.join(app, CC), "a") as f: f.write("\nuint32_t after(uint32_t k, const uint32_t *, size_t n) {\n  uint16_t first = k;\n  return k >= n ? 0 : n - first;\n}\n")
    json.dump({"parts": [{"name": "after", "matches": "Zfast.Spec.after", "module": "Zfast.Spec.Model", "sources": ["largest_rise.cc", "step.hh"], "args": ["u32", "u32[]"], "returns": "u32", "runs": 2000}]}, open(os.path.join(app, "native/native.json"), "w"))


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


# name, what is changed, what must be said (None or "+": accepted)
CASES = [
    ("C++ that follows the design", right, None),
    ("wrong only for more than 100,000 readings", wrong_when_long, "is not Zfast.Spec.Impl.largestRise, the design (as it ships)"),
    ("every pair is compared", every_pair, "largest_rise: took too long"),
    ("a program that ignores its step", ignores_its_step, "largest_rise does not use it"),
    ("a program that shares only a helper with its step", shares_only_a_helper, "largest_rise does not use it"),
    ("a step made of max and min", only_max_and_min, None),
    ("a step that is the whole design", the_whole_design, "is the whole design or the rule"),
    ("a step on three numbers", three_numbers, "largest_rise does not use it"),
    ("a step whose test has its own copy of it", own_copy_of_the_step, "+the rest in rise_step.cc, which largest_rise does not have"),
    ("a check in the step that the program never reaches", a_check_that_is_never_reached, "if it can never reach them"),
    ("the whole design behind two names", the_design_behind_two_names, "is the whole design or the rule"),
    ("a step that gives a list in a pair", a_list_in_a_pair, "a pair with a list in it cannot be a result"),
    ("a step that is wrong", wrong_step, "rise_step is not ZfastImpl.step"),
    ("a function that the design does not use", unused_function, "so it is no step of the design"),
    ("a step on a structure", step_on_a_structure, "takes or gives something else than numbers"),
    ("a step with a condition", step_with_a_condition, "a step has no `when`"),
    ("a design for another rule", another_rule, "design: Zfast.Spec.Impl.largestRise is not Zfast.Spec.otherRule"),
    ("a 16-bit copy of a number near the length", short_copy_of_a_number, "after is not Zfast.Spec.after (as it ships)"),
    ("a design that is no hole of the contract", not_a_hole, "is not a hole of the contract"),
    ("a design that writes files", writes_files, "the design:     2"),
]


def run(case):
    name, change, want = case
    with tempfile.TemporaryDirectory(prefix="mil-design-test-") as d:
        app = os.path.join(d, "zfast"); shutil.copytree(MADE, app, symlinks=True)
        try:
            change(app)
            p = subprocess.run([MIL, "native", os.path.join(app, "mil.json")], capture_output=True, text=True, timeout=800)
        except (AssertionError, subprocess.TimeoutExpired) as e: return name, want, repr(e), False
        out = p.stdout + p.stderr
        ok = p.returncode == 0 and "longer ones (up to 10000" in out and "largest_rise uses the code that both share (step.hh, line" in out and (want or "+")[1:] in out if (want or "+")[0] == "+" else p.returncode != 0 and want in out and "tested, not proven" not in out
        return name, want, out, ok and not os.path.exists(os.path.join(app, "native/planted"))


only, bad = sys.argv[1:], 0
with tempfile.TemporaryDirectory(prefix="mil-design-made-") as made:
    MADE = os.path.join(made, "zfast")
    # an app outside the checkout clones the framework: from here, not from the network
    os.environ["MIL_GIT_URL"] = ROOT
    os.environ["MIL_GIT_REV"] = subprocess.run(["git", "-C", ROOT, "rev-parse", "HEAD"], capture_output=True, text=True, check=True).stdout.strip()
    p = subprocess.run([MIL, "init", "--fast", "Zfast", "zfast"], cwd=made, capture_output=True, text=True)
    if p.returncode: sys.exit("design: FAILED: mil init --fast: " + p.stdout + p.stderr)
    part(MADE, 0, runs=2000); part(MADE, 1, runs=2000)
    p = subprocess.run([MIL, "build", os.path.join(MADE, "mil.json")], capture_output=True, text=True)  # once, not for each case
    if p.returncode: sys.exit("design: FAILED: mil build: " + p.stdout + p.stderr)
    with concurrent.futures.ThreadPoolExecutor(4) as ex:
        for name, want, out, ok in ex.map(run, [c for c in CASES if not only or any(o in c[0] for o in only)]):
            if ok: print(f"{'accepted' if (want or "+")[0] == "+" else 'refused'}: {name}", flush=True)
            else: bad += 1; print(f"FAILED: {name}: wanted {want or 'acceptance'}, got:\n{out[-1500:]}", flush=True)
sys.exit(f"design: FAILED: {bad} cases" if bad else print("design: all cases as expected"))
