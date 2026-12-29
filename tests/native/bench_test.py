#!/usr/bin/env python3
"""tests/native/bench_test.py: `tools/bench.py` prefers the better program, refuses wrong ones and a goal that is not
locked, and keeps the log. It works on copies of examples/feed (which must be built) with a short workload: the
differences it must see are large, so other work on the machine does not matter."""
import concurrent.futures, json, os, random, re, shutil, statistics, subprocess, sys, tempfile

ROOT = os.path.realpath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import bench


def bench_py(app, mode, *more):
    p = subprocess.run([sys.executable, "-I", os.path.join(ROOT, "tools/bench.py"), mode, app, *more], capture_output=True, text=True, timeout=600)
    return p.returncode, p.stdout + p.stderr


def edit(app, f, a, b):
    p = os.path.join(app, f); s = open(p).read()
    assert a in s, (f, a)
    open(p, "w").write(s.replace(a, b))


def app_in(d):
    os.makedirs(d + "/examples"); os.symlink(ROOT + "/lean", d + "/lean"); app = d + "/examples/feed"
    shutil.copytree(ROOT + "/examples/feed", app, ignore=shutil.ignore_patterns(".mil", "IMPROVEMENTS.md", "impl"))
    edit(app, "goal/workload.py", "512, 8192, 3, 8080", "256, 1024, 1, 8080")
    j = json.load(open(app + "/goal.json")); j["rounds"] = 5; json.dump(j, open(app + "/goal.json", "w"))
    j = json.load(open(app + "/native/native.json"))
    j["parts"] = [x for x in j["parts"] if x["name"] == "render"]; j["parts"][0]["runs"] = 2000  # (parts have a test of their own)
    json.dump(j, open(app + "/native/native.json", "w"))
    if os.path.exists(app + "/spec.lock"): os.remove(app + "/spec.lock")  # the short workload is not the signed one
    return app


FAST, SLOW = "if (!t.in_order) return slow", "if (true) return slow"  # the example with its shortcut switched off


def better(app):
    old = app + "-old"; shutil.copytree(app + "/native", old + "/native"); edit(old, "native/feed.cc", FAST, SLOW)
    code, out = bench_py(app, "bench", "--against", old)
    return code == 0 and re.search(r"^better: ", out, re.M), out


def worse(app):
    old = app + "-old"; shutil.copytree(app + "/native", old + "/native"); edit(app, "native/feed.cc", FAST, SLOW)
    code, out = bench_py(app, "bench", "--against", old)
    return code == 0 and re.search(r"^worse: ", out, re.M), out


def wrong(app):
    old = app + "-old"; shutil.copytree(app + "/native", old + "/native")
    edit(app, "native/main.cc", "size_t n = feed(tables,", "size_t n = user % 7 == 3 ? 0 : feed(tables,")
    code, out = bench_py(app, "bench", "--against", old)
    return code == 1 and "WRONG ANSWERS" in out, out


def unordered(app):
    edit(app, "native/main.cc", "    tables.make_index();\n", "    tables.make_index();\n    tables.in_order = true;\n")
    code, out = bench_py(app, "bench")
    return code == 1 and "posts stored out of order" in out, out


def too_big(app):
    edit(app, "goal.json", '"max": 64', '"max": 1')
    code, out = bench_py(app, "bench")
    return code == 1 and "over the limit: peak_memory_mb" in out, out


def not_locked(app):
    edit(app, "mil.json", '"goal/workload.py"', '"goal.json"')
    code, out = bench_py(app, "bench")
    return code == 1 and "goal/workload.py is not in mil.json's lock_files" in out, out


def helpers(app):
    """A server whose work is done by a process it starts: that time counts too."""
    old = app + "-old"; shutil.copytree(app + "/native", old + "/native")
    edit(app, "native/main.cc", '    std::puts("ready");\n', '    if (fork() != 0) { std::puts("ready"); std::fflush(stdout); for (;;) usleep(1000); }\n')
    code, out = bench_py(app, "bench", "--against", old)
    return code == 0 and not re.search(r"^better: ", out, re.M), out


def remembers(app):
    """Keeping old responses must not pay, because no request comes twice."""
    old = app + "-old"; shutil.copytree(app + "/native", old + "/native")
    edit(app, "native/main.cc", "    uint32_t user, before;\n", "    static std::unordered_map<std::string, std::string> kept;\n    auto [k, fresh] = kept.try_emplace(std::string(r));\n    if (!fresh) { out += k->second; return true; }\n    size_t from = out.size();\n    uint32_t user, before;\n")
    s = open(app + "/native/main.cc").read(); i = s.index("    return true;", s.index("size_t from = out.size()"))
    open(app + "/native/main.cc", "w").write(s[:i] + "    k->second = out.substr(from);\n" + s[i:])
    code, out = bench_py(app, "bench", "--against", old)
    return code == 0 and not re.search(r"^better: ", out, re.M), out


def the_best_is_wrong(app):
    """The best version fails after the goal got stricter: the next right one takes its place. And a repair needs no gain."""
    code, out = bench_py(app, "improve", "--idea", "start"); said = out
    ok = code == 0
    b = app + "/native/feed.cc"; s = open(b).read()
    open(b, "w").write(s + "\nstatic char big[80 << 20];\nstruct Use { Use() { for (size_t i = 0; i < sizeof big; i += 4096) const_cast<volatile char &>(big[i]) = 1; } } use;\n")
    edit(app, "goal.json", '"max": 64', '"max": 640')
    code, out = bench_py(app, "improve", "--correct", "--idea", "a repair"); said += out; ok = ok and code == 0
    edit(app, "goal.json", '"max": 640', '"max": 64')
    open(b, "w").write(s + "\n// small again\n")
    code, out = bench_py(app, "improve", "--idea", "small again"); said += out
    rows = [r[3] for r in bench.rows(app)]
    ok = ok and code == 0 and rows == ["start", "correction", "start"] and "over the limit" in bench.rows(app)[-1][4]
    edit(app, "native/cases.py", "users = ", "users  = ")  # new tests, the same program
    ok = ok and bench.version(app) == bench.rows(app)[-1][5]
    edit(app, "native/feed.cc", "// small again", "syntax error")
    code, out = bench_py(app, "improve", "--idea", "does not compile"); said += out
    return ok and code == 1 and len(bench.rows(app)) == 3, said + str(bench.rows(app))


def the_log(app):
    said, first = "", open(app + "/native/feed.cc").read()
    def step(want, *a):
        nonlocal said
        code, out = bench_py(app, *a); said += out
        return code == want
    ok = step(0, "improve", "--idea", "start | here")
    ok = ok and step(1, "improve", "--idea", "nothing") and "nothing changed" in said
    edit(app, "native/feed.cc", FAST, SLOW)
    ok = ok and step(1, "improve", "--idea", "without the shortcut") and "dead end" in said
    ok = ok and step(0, "restore") and open(app + "/native/feed.cc").read() == first
    edit(app, "native/feed.cc", "next[-1])) merged[k++] = page[i++];", "next[-1])) merged[k++] = page[i++] ^ (k == 19);")
    ok = ok and step(1, "improve", "--idea", "wrong on the last place") and "REJECTED" in said
    rows = [(r[2], r[3]) for r in bench.rows(app)]
    ok = ok and rows == [("start / here", "start"), ("without the shortcut", "dead end"), ("wrong on the last place", "rejected")]
    edit(app, "IMPROVEMENTS.md", "| start / here | start |", "| start / here | start | "); shutil.rmtree(app + "/.mil/best")
    ok = ok and step(1, "bench") and "is in neither" in said  # it never compares with the wrong version
    return ok, said + str(rows)


def luck(_):
    """Between equal programs, the interval must exclude zero in about 1 of 100 series, not more."""
    rng = random.Random(1)
    hits = sum(not (lo <= 0 <= hi) for lo, _, hi in (bench.interval([rng.gauss(0, 0.1) for _ in range(10)]) for _ in range(20000)))
    return 0.007 < hits / 20000 < 0.013, f"{hits / 20000}"


CASES = [("a faster program is better", better), ("a slower one is worse", worse), ("wrong answers have no speed", wrong),
         ("data out of order is part of the workload", unordered), ("over a limit", too_big), ("a workload that is not locked", not_locked),
         ("the log: start, dead end, rejected, restore", the_log), ("equal programs", luck),
         ("work done by another process counts", helpers), ("keeping old responses does not pay", remembers), ("a best version that has become wrong", the_best_is_wrong)]


def run(case):
    with tempfile.TemporaryDirectory(prefix="mil-bench-test-") as d:
        try: ok, out = case[1](app_in(d))
        except Exception as e: ok, out = False, repr(e)
        return case[0], ok, out


bad = 0
with concurrent.futures.ThreadPoolExecutor(3) as ex:
    for name, ok, out in ex.map(run, [c for c in CASES if not sys.argv[1:] or any(a in c[0] for a in sys.argv[1:])]):
        print(f"as expected: {name}" if ok else f"FAILED: {name}:\n{out[-2500:]}", flush=True); bad += not ok
sys.exit(f"bench: FAILED: {bad} cases" if bad else print("bench: all cases as expected"))
