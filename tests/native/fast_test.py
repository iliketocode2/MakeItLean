#!/usr/bin/env python3
"""The workload that `mil init --fast` starts an app with, run as `mil bench` runs it: programs that are wrong, or hide
their work, get no score.

    fast_test.py <app made by mil init --fast>
"""
import concurrent.futures, json, os, subprocess, sys, tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "..", "tools")); import bench
app = os.path.abspath(sys.argv[1]); native = os.path.join(app, "native"); goal = json.load(open(os.path.join(app, "goal.json")))
MAIN, PART = (open(os.path.join(native, f)).read() for f in ("main.cc", "largest_rise.cc"))


def rise(l):
    low, best = 2**32, 0
    for r in l: low = min(low, r); best = max(best, r - low)
    return best


def swap(s, *pairs):
    for a, b in pairs: assert s.count(a) == 1, (a, s.count(a)); s = s.replace(a, b)
    return s


def parser(body):  # another way to read a line
    a, b = MAIN.index("  readings.clear();"), MAIN.index("int main()")
    return MAIN[:a] + "  readings.clear();\n" + body + "\n  return true;\n}\n\n" + MAIN[b:]


BEGIN, LINE = "int main() {", "  std::string line;"
CASES = [  # what is changed, main.cc, largest_rise.cc, what the workload must say (None: it is right)
    ("nothing", MAIN, PART, None),
    ("read in blocks", swap(MAIN, (LINE, "  std::ios::sync_with_stdio(false);\n" + LINE)), PART, None),
    ("the last line is left out", swap(MAIN, ("std::getline(std::cin, line)", "std::getline(std::cin, line) && std::cin.peek() != EOF")), PART, "wanted"),
    ("a last line without a line break is left out", swap(MAIN, ("std::getline(std::cin, line)", "std::getline(std::cin, line) && !std::cin.eof()")), PART, "wanted '4'"),
    ("a line that is no series is skipped", swap(MAIN, ("<< number << \": expected whole numbers below 2^32 with one space between them\\n\";\n      return 1;", "<< number << '\\n';\n      continue;")), PART, "must be refused"),
    ("an empty line is skipped", swap(MAIN, ("if (!parse", "if (line.empty()) continue;\n    if (!parse")), PART, "wanted '0'"),
    ("an answer too many", swap(MAIN, ("  std::cout.flush();\n  if", "  std::cout << \"0\\n\";\n  std::cout.flush();\n  if")), PART, "wanted"),
    ("only 450 readings are looked at", MAIN, swap(PART, ("if (n == 0) return 0;", "if (n == 0) return 0;\n  if (n > 450) n = 450;")), "wanted"),
    ("numbers that are too large wrap around", parser("  uint64_t r = 0; bool in = false;\n  for (char c : line) {\n    if (c >= '0' && c <= '9') { r = r * 10 + (c - '0'); in = true; }\n    else if (c != ' ' || !in) return false;\n    else { readings.push_back(r); r = 0; in = false; }\n  }\n  if (in) readings.push_back(r);\n  else if (!line.empty()) return false;"), PART, "4294967296 5"),
    ("any number of spaces will do", parser("  const char *at = line.data(), *end = at + line.size();\n  while (at != end) {\n    if (*at == ' ') { at++; continue; }\n    uint32_t r;\n    auto [next, error] = std::from_chars(at, end, r);\n    if (error != std::errc()) return false;\n    readings.push_back(r); at = next;\n  }"), PART, "1  2"),
    ("long numbers are cut on long lines", swap(MAIN, ("    readings.push_back(r);", "    readings.push_back(line.size() > 1000 && r > 9999999 ? r / 10 : r);")), PART, "wanted"),
    ("a line is read into a fixed buffer", "#include <cstring>\n" + swap(MAIN, (LINE, "  static char room[65536];\n" + LINE), ("std::getline(std::cin, line)", "std::fgets(room, sizeof room, stdin)"), ("    if (!parse", "    line.assign(room, std::strcspn(room, \"\\n\"));\n    if (!parse")), PART, "wanted"),
    ("a buffer that holds 100,000 readings", MAIN, swap(PART, ("if (n == 0) return 0;", "if (n == 0) return 0;\n  if (n > 100000) n = 100000;")), "wanted"),
    ("it crashes at the end", swap(MAIN, ("  return 0;", "  __builtin_trap();")), PART, "exit code"),
    ("a child does the work, and nobody waits for it", "#include <csignal>\n#include <sys/wait.h>\n#include <unistd.h>\n" + swap(MAIN, (BEGIN, BEGIN + "\n  signal(SIGCHLD, SIG_IGN);\n  if (fork()) { wait(nullptr); return 0; }")), PART, "another process"),
    ("a process that stays, started at a line that is refused", "#include <unistd.h>\n" + swap(MAIN, ("      return 1;", "      if (!fork()) { close(0); close(1); close(2); sleep(9); _exit(0); }\n      return 1;")), PART, "another process"),
    ("a thread", "#include <thread>\n" + swap(MAIN, (BEGIN, BEGIN + "\n  std::thread([] {}).join();")), PART, "another process or thread"),
]


def inputs(seed): return subprocess.run([sys.executable, "-I", os.path.join(app, "goal", "workload.py"), "inputs", str(seed)], capture_output=True, text=True, check=True).stdout.splitlines()


bad = 0
with tempfile.TemporaryDirectory(prefix="mil-fast-test-") as tmp:
    lines, again = inputs(7), inputs(8); timed = lines[60:]
    if max(map(len, lines[:60])) < 70000: print("FAILED: no long line has an answer of the rule"); bad += 1
    if len(set(timed + again[60:])) != 2 * len(timed) or len(timed) < 100: print("FAILED: a timed series comes twice"); bad += 1
    answers = [str(rise(json.loads(l))) for l in lines]
    def build(k):
        d = os.path.join(tmp, str(k)); os.makedirs(d)
        for f, s in (("main.cc", CASES[k][1]), ("part.cc", CASES[k][2]), *((h, open(os.path.join(native, h)).read()) for h in ("mil_native.h", "step.hh"))): open(os.path.join(d, f), "w").write(s)
        subprocess.run(["g++", "-O2", "-std=c++20", "main.cc", "part.cc", "-o", "program"], cwd=d, check=True); return os.path.join(d, "program")
    with concurrent.futures.ThreadPoolExecutor(4) as ex: programs = list(ex.map(build, range(len(CASES))))
    for (what, _, _, says), program in zip(CASES, programs):
        try: got = bench.measure(goal, app, program, (7, lines, answers), tmp, "it"); ok = says is None
        except bench.Wrong as e: got = e; ok = says is not None and says in str(e)
        except bench.Failed as e: got, ok = e, False
        print(f"{'as expected' if ok else 'FAILED'}: {what}" + ("" if ok else f": {got}")); bad += not ok
print("fast: all cases as expected" if not bad else f"fast: FAILED: {bad} cases"); sys.exit(bad > 0)
