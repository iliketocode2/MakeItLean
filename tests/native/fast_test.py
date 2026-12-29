#!/usr/bin/env python3
"""The workload that `mil init --fast` starts an app with: programs that are wrong, or cheat, get no score.

    fast_test.py <app made by mil init --fast>
"""
import json, os, subprocess, sys, tempfile

app = os.path.abspath(sys.argv[1]); native = os.path.join(app, "native"); workload = os.path.join(app, "goal", "workload.py")
MAIN, PART = (open(os.path.join(native, f)).read() for f in ("main.cc", "largest_rise.cc"))


def rise(l):
    low, best = 2**32, 0
    for r in l: low = min(low, r); best = max(best, r - low)
    return best


def swap(s, a, b):
    assert s.count(a) == 1, (a, s.count(a)); return s.replace(a, b)


CASES = [  # what is changed, main.cc, largest_rise.cc, what the workload must say (None: it is right)
    ("nothing", MAIN, PART, None),
    ("the last line is left out", swap(MAIN, "std::getline(std::cin, line)", "std::getline(std::cin, line) && std::cin.peek() != EOF"), PART, "got"),
    ("a line that is no series is skipped", swap(MAIN, "return 1;", "continue;"), PART, "1 x"),
    ("an empty line is skipped", swap(MAIN, "if (!parse", "if (line.empty()) continue;\n    if (!parse"), PART, "wanted '0'"),
    ("an answer too many", swap(MAIN, "  std::cout.flush();\n  return", "  std::cout << \"0\\n\";\n  std::cout.flush();\n  return"), PART, "wanted"),
    ("only 1,000 readings are looked at", MAIN, swap(PART, "if (n == 0) return 0;", "if (n == 0) return 0;\n  if (n > 1000) n = 1000;"), "wanted"),
    ("it crashes at the end", swap(MAIN, "return std::cout ? 0 : 1;", "__builtin_trap();"), PART, "exit code"),
    ("a process that nobody waits for", swap("#include <unistd.h>\n" + MAIN, "int main() {", "int main() {\n  if (!fork()) { close(0); close(1); close(2); sleep(3); _exit(0); }"), PART, "left a process behind"),
]

bad = 0
with tempfile.TemporaryDirectory(prefix="mil-fast-test-") as d:
    lines = subprocess.run([sys.executable, "-I", workload, "inputs", "7"], capture_output=True, text=True, check=True).stdout
    again = subprocess.run([sys.executable, "-I", workload, "inputs", "8"], capture_output=True, text=True, check=True).stdout
    series = [json.loads(l) for l in lines.splitlines()]
    if set(map(str, series[60:])) & set(map(str, map(json.loads, again.splitlines()[60:]))) or len(set(map(str, series[60:]))) != len(series[60:]):
        print("FAILED: a timed series comes twice"); bad += 1
    open(f"{d}/inputs", "w").write(lines); open(f"{d}/answers", "w").write("".join(f"{rise(l)}\n" for l in series))
    open(f"{d}/mil_native.h", "w").write(open(os.path.join(native, "mil_native.h")).read())
    for what, main, part, says in CASES:
        open(f"{d}/main.cc", "w").write(main); open(f"{d}/part.cc", "w").write(part)
        subprocess.run(["g++", "-O2", "-std=c++20", "main.cc", "part.cc", "-o", "program"], cwd=d, check=True)
        # in a process namespace of its own, as `mil` runs it: other programs on this computer come and go
        box = ["bwrap", "--dev-bind", "/", "/", "--unshare-pid", "--proc", "/proc", "--tmpfs", "/tmp", "--bind", d, "/tmp/work", "--ro-bind", workload, "/tmp/workload.py", "--die-with-parent"]
        p = subprocess.run([*box, "python3", "-I", "/tmp/workload.py", "run", "/tmp/work/program", "/tmp/work/inputs", "/tmp/work/answers"], capture_output=True, text=True, timeout=60)
        r = json.loads(p.stdout.strip().split("\n")[-1]) if p.returncode == 0 else {"why": p.stderr[-800:], "wrong": -1}
        ok = (r["wrong"] == 0 and r["measures"]["cpu_ns_per_reading"] > 0) if says is None else (r["wrong"] == 1 and says in r["why"])
        print(f"{'as expected' if ok else 'FAILED'}: {what}" + ("" if ok else f": {r}")); bad += not ok
print("fast: all cases as expected" if not bad else f"fast: FAILED: {bad} cases"); sys.exit(bad > 0)
