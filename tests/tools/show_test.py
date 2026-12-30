#!/usr/bin/env python3
"""tests/tools/show_test.py: what `tools/show.py` shows for a `mil` that prints given lines and ends with a given code. It
must never make a failure look like a pass, or leave out a warning; the full output must be in the file."""
import concurrent.futures, json, os, pty, re, signal, struct, subprocess, sys, tempfile, termios, time, fcntl

ROOT = os.path.realpath(os.path.join(os.path.dirname(__file__), "..", ".."))
SHOW, MIL = os.path.join(ROOT, "tools/show.py"), os.path.join(ROOT, "cli/.lake/build/bin/mil")
BLANK = "warning: Demo/Spec/Contract.lean:13:4: declaration uses `sorry`"
STEPS = ["== spec gates", BLANK, "info: gate: OK", "== comparator", BLANK, "ACCEPTED: all obligations proven against the spec", "@mil step native", "@mil at 3 12 bugs planted in part"]
TESTED = "tested, not proven: part is Demo.Spec.rule (module Demo.Spec.Model, not frozen): 20011 inputs (the longest array: 20014 elements), not tied to a design, 9 of 10 planted bugs noticed (at least 70% asked for), seed 1"
CHANGE = "cost_ns 100 to 20: -80.0% (99% interval -82.0% to -78.0%)"
SIGNED = "AUDIT PASSED (spec lock " + "a" * 64 + ", the signed-off id)"
GREEN, YELLOW, RED = "\x1b[32;1m", "\x1b[33;1m", "\x1b[31;1m"


def app_in(d):
    app = os.path.join(d, "demo"); os.makedirs(app)
    json.dump({"hole_files": ["Demo/Spec/Contract.lean"]}, open(app + "/mil.json", "w"))
    json.dump({"measure": {"name": "cost_ns", "better": "lower"}}, open(app + "/goal.json", "w"))
    return app


def fake(d, lines, code, wait=0):
    f = os.path.join(d, "mil"); json.dump(lines, open(f + ".json", "w"))
    open(f, "w").write(f"#!/usr/bin/env python3\nimport json, os, sys, time\nassert os.environ['MIL_OUTPUT'] == 'full'\nfor l in json.load(open({f + '.json'!r})): print(l, flush=True); time.sleep({wait})\nsys.exit({code})\n")
    os.chmod(f, 0o755); return f


def piped(d, lines, code, *args, **env):
    app = app_in(d)
    p = subprocess.run([sys.executable, "-I", SHOW, fake(d, lines, code), *(args or ("improve", app + "/mil.json", "an idea"))], capture_output=True, env={**os.environ, "LC_ALL": "C.UTF-8", **env}, cwd=app)
    return p.returncode, p.stdout.decode("utf-8", "replace") + p.stderr.decode(), app


def terminal(cmd, cwd, columns=80, stop=None, **env):
    """What a person sees, with colors: (exit code, everything written)."""
    main, side = pty.openpty(); fcntl.ioctl(side, termios.TIOCSWINSZ, struct.pack("HHHH", 24, columns, 0, 0))
    e = {k: v for k, v in os.environ.items() if k not in ("NO_COLOR", "MIL_OUTPUT")}
    p = subprocess.Popen(cmd, stdin=side, stdout=side, stderr=side, cwd=cwd, start_new_session=True, env={**e, "TERM": "xterm", "LC_ALL": "C.UTF-8", **env}, preexec_fn=lambda: fcntl.ioctl(0, termios.TIOCSCTTY, 0))
    os.close(side); out = b""; at = time.monotonic()
    while True:
        try: b = os.read(main, 65536)
        except OSError: break
        if not b: break
        out += b
        if stop and time.monotonic() - at > stop: os.write(main, b"\x03"); stop = None
    os.close(main); return p.wait(), out.decode("utf-8", "replace")


def on_terminal(d, lines, code, *args, wait=0, **more):
    app = app_in(d); return *terminal([sys.executable, "-I", SHOW, fake(d, lines, code, wait), *(args or ("improve", app + "/mil.json", "an idea"))], app, **more), app


def kept(d):
    lines = STEPS + ["  not noticed: a.cc:3: `<` to `<=`", "part: 9 of 10 planted bugs noticed (1 more changed nothing)", TESTED, "WARNING: the goal is not signed off (no spec.lock)", f"idea 2 KEPT: {CHANGE}"]
    code, out, app = piped(d, lines, 0)
    log = os.listdir(app + "/.lake/mil"); full = open(f"{app}/.lake/mil/{log[0]}").read()
    return code == 0 and all(x in out for x in ("KEPT  idea 2", "-80.0%", "9 of 10", "a.cc:3", "not tied to a design", "goal is not signed off", "✓ The design is proven", log[0])) \
        and "sorry" not in out and "@mil" not in out + full and full.splitlines() == [l for l in lines if not l.startswith("@mil")], out


def rejected(d):
    code, out, _ = piped(d, STEPS + ["idea 3 REJECTED before measuring: mil native: FAILED (seed 7): part is not Demo.Spec.rule (as it ships):", "  input:  [1,2]", "  Lean:   3", "  part: answered 66"], 1)
    return code == 1 and all(x in out for x in ("REJECTED  idea 3", "input:  [1,2]", "Lean:   3", "answered 66", "✗ The C++ matches")) and "KEPT" not in out and "PASSED" not in out, out


def dead_end(d):
    code, out, _ = piped(d, STEPS + ["idea 4: dead end: cost_ns 100 to 101: +1.0% (99% interval -2.0% to +4.0%): no clear difference (a gain above about 3% would have shown). `mil improve --restore` puts the best version back"], 1)
    return code == 1 and "DEAD END  idea 4" in out and "--restore" in out and "FAILED" not in out and "✗" not in out, out


def fails_after_a_pass(d):
    """What the app's own code prints during a build must not decide."""
    outs = []
    for i, said in enumerate(([SIGNED], ["idea 9 KEPT: " + CHANGE], ["CHECK PASSED (all)"])):
        os.mkdir(f"{d}/{i}"); app = f"{d}/{i}/demo/mil.json"
        outs.append(piped(f"{d}/{i}", STEPS + said + ["error: it does not build", "mil: `lake build` failed (exit 1)"], 1, *(("audit", app), ("improve", app, "x"), ("check", app))[i]))
    return all(c == 1 and "FAILED: mil" in o and "it does not build" in o and not re.search(r"│ .*(PASSED|KEPT)", o) and "DONE" not in o for c, o, _ in outs), str([o for _, o, _ in outs])


def no_verdict(d):
    code, out, _ = piped(d, ["== spec gates", "error: Demo/Spec/Model.lean:3:1: unknown identifier 'x'", "mil: `lake build` failed (exit 1)"], 1, "check", d + "/demo/mil.json")
    return code == 1 and "FAILED: mil check" in out and "unknown identifier" in out and "✗ The rule is well formed" in out, out


def other_blanks(d):
    """Only the contract's blanks are expected."""
    code, out, _ = piped(d, STEPS + ["warning: DemoImpl/Proofs.lean:9:8: declaration uses `sorry`", "CHECK PASSED (a development check)"], 0, "check", d + "/demo/mil.json")
    return code == 0 and "DemoImpl/Proofs.lean:9:8" in out, out


def audits(d):
    """Green is for a signed app that was checked against the id its owner kept."""
    out = []
    for i, (last, color) in enumerate(((SIGNED, GREEN), ("AUDIT PASSED (UNFROZEN SPEC)", YELLOW), ("AUDIT PASSED (spec lock aa; not checked against a signed-off id: compare it)", YELLOW), (SIGNED + " -- PROGRAM NOT CHECKED: demo. Nothing above shows", YELLOW))):
        os.mkdir(f"{d}/{i}"); code, said, _ = on_terminal(f"{d}/{i}", STEPS + ["NOT SIGNED: REQUIREMENTS.md", last], 0, "audit", f"{d}/{i}/demo/mil.json")
        out.append(code == 0 and f"{color}AUDIT PASSED" in said and "NOT SIGNED: REQ" in said and all(w in said for w in last[13:].split()[:4]))
    return all(out), str(out)


def escapes(d):
    code, out, app = piped(d, ["== spec gates", "warning: \x1b[2J\x1b]0;title\x07\x1b[32mlooks fine\r\x9b1A", "mil: failed"], 1)
    return code == 1 and "\x1b" not in out and "\x07" not in out and "\x9b" not in out and "looks fine" in out, repr(out)


def plain_text(d):
    code, out, _ = piped(d, STEPS + [TESTED, f"idea 2 KEPT: {CHANGE}"], 0, LC_ALL="C")
    return code == 0 and out.isascii() and "KEPT  idea 2" in out and "####" in out, out


def through_a_link(d):
    app = app_in(d); os.mkdir(d + "/else"); os.symlink(d + "/else", app + "/.lake")
    p = subprocess.run([sys.executable, "-I", SHOW, fake(d, STEPS + [f"idea 2 KEPT: {CHANGE}"], 0), "improve", app + "/mil.json", "x"], capture_output=True, text=True)
    return p.returncode == 0 and os.listdir(d + "/else") == [] and "KEPT" in p.stdout, p.stdout + p.stderr


def fits(d):
    code, out, _ = on_terminal(d, STEPS + ["@mil step measure"] + [f"@mil at {k} 10 rounds" for k in range(10)] + [TESTED, f"idea 2 KEPT: {CHANGE}"], 0, wait=0.12, columns=60)
    seen = [re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", l) for l in re.split(r"\r\n|\r\x1b\[K", out)]
    seen = [l for l in seen if "Full output" not in l]  # (a path is not cut: it is there to be copied)
    return code == 0 and max(map(len, seen)) < 60 and any("5/10" in l for l in seen) and out.rfind("\x1b[?25h") > out.rfind("\x1b[?25l"), f"widest {max(map(len, seen))}\n{seen}"


def no_color(d):
    code, out, _ = on_terminal(d, STEPS + [f"idea 2 KEPT: {CHANGE}"], 0, NO_COLOR="1")
    return code == 0 and not re.search(r"\x1b\[[\d;]*m", out) and "KEPT  idea 2" in out, repr(out[-600:])


def stopped(d):
    code, out, _ = on_terminal(d, STEPS + ["info: x"] * 200, 0, wait=0.1, stop=1)
    return code == 130 and "stopped" in out and "DONE" not in out and out.rfind("\x1b[?25h") > out.rfind("\x1b[?25l"), repr(out[-600:])


def who_gets_what(d):
    """`mil` itself: a terminal gets the short output, a pipe the full one, unless asked otherwise."""
    full = subprocess.run([MIL, "doctor"], capture_output=True, text=True); a = full.stdout
    b = subprocess.run([MIL, "--short", "doctor"], capture_output=True, text=True).stdout
    c = terminal([MIL, "doctor"], d)[1]; e = terminal([MIL, "--verbose", "doctor"], d)[1]; g = terminal([MIL, "doctor"], d, TERM="dumb")[1]
    wrong = subprocess.run([MIL, "--short", "check", d + "/none/mil.json"], capture_output=True, text=True)
    return "PASS  lake" in a and "✓" not in a and "✓" in b and "✓" in c and "\x1b[" in c and "✓" not in e + g and wrong.returncode == 1 and "FAILED: mil check" in wrong.stdout, "\n".join((a, b, c, e, g, wrong.stdout))


def help_and_flags(d):
    r = lambda *a: subprocess.run([MIL, *a], capture_output=True, text=True, cwd=app_dir)
    app_dir = app_in(d); h, late, wrong = r("--help"), r("improve", "mil.json", "--restore"), r("nonsense")
    return h.returncode == 0 and "mil improve" in h.stdout and late.returncode == 2 and "flags come before it" in late.stderr and sorted(os.listdir(app_dir)) == ["goal.json", "mil.json"] \
        and wrong.returncode == 2 and "mil --help" in wrong.stderr, str((h, late, wrong))


CASES = [kept, rejected, dead_end, fails_after_a_pass, no_verdict, other_blanks, audits, escapes, plain_text, through_a_link, fits, no_color, stopped, who_gets_what, help_and_flags]


def run(case):
    with tempfile.TemporaryDirectory(prefix="mil-show-test-") as d:
        try: ok, out = case(d)
        except Exception as e: ok, out = False, repr(e)
        return case.__name__, ok, out


bad = 0
with concurrent.futures.ThreadPoolExecutor(4) as ex:
    for name, ok, out in ex.map(run, [c for c in CASES if not sys.argv[1:] or c.__name__ in sys.argv[1:]]):
        if not ok: bad += 1; print(f"FAILED: {name}:\n{out[-2500:]}")
sys.exit(f"show_test: FAILED: {bad} cases" if bad else print(f"show_test: {len(CASES)} passed, 0 failed"))
