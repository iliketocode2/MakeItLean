"""The self-test's and the differential test's own rules: `python3 -I tests/tools/tools_test.py`."""
import importlib.util, os, subprocess, sys, tempfile

sys.dont_write_bytecode = True
TOOLS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "tools")
spec = importlib.util.spec_from_file_location("selftest", os.path.join(TOOLS, "selftest.py"))
selftest = importlib.util.module_from_spec(spec); spec.loader.exec_module(selftest)
passed = 0


def check(what, ok):
    global passed
    if not ok: print(f"tools_test: FAILED: {what}"); sys.exit(1)
    passed += 1


def code(src): return "".join(c for c, m in zip(src, selftest.code_mask(src)) if m)


# a quote as a character opens no string: the comment after it stays a comment
for quote in ("'\"'", "'\\\"'", "'\\''", "'a'", "'\\x22'"):
    src = f"def q := {quote} -- not code: x == 1 && y"
    check(f"a comment after {quote}", "not code" not in code(src))
check("x' is a name", "&& y" in code("def f x' := x' && y -- z") and "z" not in code("def f x' := x' && y -- z"))
check("a comment inside a string is code", "--" in code('def s := "a -- b"'))
check("code in a string's braces, and strings in that", "&& y" in code('def s := s!"{f "--" {a := 1}} -- {x}" && y -- z'))
check("no comment after it is code", "z" not in code('def s := s!"{f "--" {a := 1}} -- {x}" && y -- z'))
check("a raw string", "&& y" in code('def s := r#"a " -- b"# && y'))
check("code after `open … in` is code", "&& y" in code("open Nat in def f := x && y"))

check("the space after an `open … in`", "f x" in code("open Nat in f x"))
src = 'def a := "/-" ++ s!"{b "-/"}" /- c /- d -/ -/ && e -- f\n'
blank = selftest.without_comments(src)
check("only comments are blanked", blank == 'def a := "/-" ++ s!"{b "-/"}"' + " " * 18 + "&& e     \n")

with tempfile.TemporaryDirectory() as d:
    f = os.path.join(d, "Shell.lean")
    with open(f, "wb") as h: h.write(b"def a := 1\r\ndef b := 2\n")
    selftest.write(f, selftest.read(f))
    with open(f, "rb") as h: check("line ends are kept", h.read() == b"def a := 1\r\ndef b := 2\n")

    def program(name, text):
        p = os.path.join(d, name)
        with open(p, "w") as h: h.write("#!/bin/bash\n" + text + "\n")
        os.chmod(p, 0o755); return p
    gen = os.path.join(d, "gen.py")
    with open(gen, "w") as h: h.write("def gen(rng, n):\n    return ['x'] * n\n")
    good = program("good", "while read -r l; do echo ok; done")
    for what, oracle, want in (("a sound oracle", good, 0), ("an oracle that dies", program("dies", "exit 3"), 2),
                               ("an oracle that stops early", program("early", "read -r l; echo ok"), 2),
                               ("an oracle that differs", program("other", "while read -r l; do echo no; done"), 1)):
        p = subprocess.run([sys.executable, "-I", os.path.join(TOOLS, "difftest.py"), "--sut", good, "--oracle", oracle,
                            "--gen", gen, "--runs", "2", "--length", "5"], capture_output=True, text=True)
        check(f"{what}: exit {want}, got {p.returncode}: {p.stdout}", p.returncode == want and (want == 1) == ("DISAGREEMENT" in p.stdout))
print(f"tools_test: {passed} passed, 0 failed")
