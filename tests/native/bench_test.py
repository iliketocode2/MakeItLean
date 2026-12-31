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
    edit(app, "native/merge.hh", "next[-1])) merged[k++] = page[i++];", "next[-1])) merged[k++] = page[i++] ^ (k == 19);")
    ok = ok and step(1, "improve", "--idea", "wrong on the last place") and "REJECTED" in said
    rows = [(r[2], r[3]) for r in bench.rows(app)]
    ok = ok and rows == [("start / here", "start"), ("without the shortcut", "dead end"), ("wrong on the last place", "rejected")]
    edit(app, "IMPROVEMENTS.md", "| start / here | start |", "| start / here | start | "); shutil.rmtree(app + "/.mil/versions")
    edit(app, "native/feed.cc", FAST, SLOW)
    ok = ok and step(1, "bench") and "is in neither" in said  # it never compares with the wrong version
    return ok, said + str(rows)


def included(app):
    """A file that the program includes is part of its version, and what was kept is never overwritten."""
    main, inc = app + "/native/main.cc", app + "/native/tune.inc"
    s = open(main).read(); open(main, "w").write(s + '\n#include "tune.inc"\n'); open(inc, "w").write("// good\n")
    v = bench.version(app); first = bench.store(app); bench.add_row(app, "start", "start", "1", v)
    open(inc, "w").write("// slow\n"); w = bench.version(app)
    ok = v != w and bench.best(app) == first and open(first + "/native/tune.inc").read() == "// good\n"
    bench.store(app); bench.restore(app)
    ok = ok and open(inc).read() == "// good\n" and open(bench.stored(app, w) + "/native/tune.inc").read() == "// slow\n"
    with tempfile.TemporaryDirectory() as tmp: bench.compile_program(app, tmp, "it")  # and the compiler finds it
    open(app + "/native/notes.txt", "w").write("x"); ok = ok and bench.version(app) == v
    edit(app, "native/main.cc", '"tune.inc"', '"notes.txt"')  # what is not part of the version cannot be compiled in
    try:
        with tempfile.TemporaryDirectory() as tmp: bench.compile_program(app, tmp, "it")
        return False, "it compiled a file that is not part of the version"
    except bench.Failed as e: return ok and "notes.txt" in str(e), str(e)


def restores(app):
    """`--restore` puts the program back, and loses no test, note or earlier attempt."""
    v = bench.version(app); bench.store(app); bench.add_row(app, "start", "start", "1", v)
    read = lambda f: open(os.path.join(app, f)).read()
    first = read("native/feed.cc")
    for n in (1, 2):  # the same attempt twice, with other tests
        open(app + "/native/feed.cc", "w").write(first + "// slower\n"); open(app + "/native/cases.py", "a").write(f"# test {n}\n")
        open(app + "/native/todo.txt", "w").write(f"note {n}"); bench.store(app); bench.restore(app)
        if (read("native/feed.cc"), read("native/todo.txt")) != (first, f"note {n}") or f"# test {n}" not in read("native/cases.py"): return False, f"round {n}"
    saved = app + "/.mil/before-restore/"
    ok = sorted("# test 2" in open(f"{saved}{d}/native/cases.py").read() for d in os.listdir(saved)) == [False, True]
    # an attempt with a file of its own, which native.json names
    open(app + "/native/extra.cc", "w").write("int extra;\n"); parts = read("native/native.json")
    edit(app, "native/native.json", '"render.cc"', '"render.cc", "extra.cc"'); bench.restore(app)
    return ok and not os.path.exists(app + "/native/extra.cc") and read("native/native.json") == parts, str(os.listdir(saved))


def one_bad_run(_):
    """A limit just missed, or one crash, is tried again. Wrong answers are not, and nothing that keeps failing passes."""
    real, said = bench.measure, []
    def runs(*results):
        left = list(results)
        def fake(*_):
            r = left.pop(0)
            if isinstance(r, Exception): raise r
            return r
        return fake
    over, crash, wrong = bench.Over("over the limit"), bench.Failed("the workload failed"), bench.Wrong("WRONG ANSWERS")
    try:
        for f, results, want in ((bench.measure_old, (over, 7), 7), (bench.measure_old, (crash, over, 7), 7), (bench.measure_old, (over, over, over), bench.Over),
                                 (bench.measure_old, (wrong, 7), bench.Wrong), (bench.measure_new, (over, 7), 7), (bench.measure_new, (over, over, 7), bench.Over),
                                 (bench.measure_new, (crash, 7), bench.Failed), (bench.measure_new, (wrong, 7), bench.Wrong)):
            bench.measure = runs(*results)
            try: got = f(*[None] * 5)
            except bench.Failed as e: got = type(e)
            if got != want: said.append(f"{f.__name__} {results}: {got}")
    finally: bench.measure = real
    return not said, str(said)


def answers_out_of_sight(app):
    """The program cannot read the questions or the right answers: not as a file, and not from the pipes that the workload read."""
    open(app + "/goal/peek.py", "w").write("""import json, os, subprocess, sys
questions, right = open(sys.argv[3]).read(), open(sys.argv[4]).read()
mine = f"/proc/{os.getpid()}/fd"
seen = subprocess.run([sys.argv[2], "/dev/stdin", f"{mine}/0", f"{mine}/{sys.argv[3].rsplit('/', 1)[1]}", *("/work/" + f for f in os.listdir("/work") if f != "program")], capture_output=True, text=True).stdout
print(json.dumps({"wrong": 0 if right == f"{31336 + 1}\\n" and questions == f"{52341 + 1}\\n" else 1, "measures": {"m": 2 if str(31336 + 1) in seen or str(52341 + 1) in seen else 1}}))
""")
    goal = {"workload": "goal/peek.py", "measure": {"name": "m"}, "limits": []}
    with tempfile.TemporaryDirectory() as tmp: r = bench.measure(goal, app, "/usr/bin/cat", (1, ["52342"], ["31337"]), tmp, "it")
    return r == 1, f"{r}"


def repair_that_is_wrong(app):
    code, out = bench_py(app, "improve", "--idea", "start"); v = bench.version(app)
    edit(app, "native/main.cc", "size_t n = feed(tables,", "size_t n = user % 7 == 3 ? 0 : feed(tables,")
    code2, out2 = bench_py(app, "improve", "--correct", "--idea", "a wrong repair"); r = bench.rows(app)
    return code == 0 and code2 == 1 and [x[3] for x in r] == ["start", "rejected"] and "wanted" in r[1][4] and bench.version(bench.best(app)) == v, out + out2 + str(r)


def hidden_helpers(app):
    """Children that are gone before the clock is read again would take their time with them. Some end while it is read."""
    edit(app, "native/main.cc", "int main(int argc, char **argv) {\n", "#include <csignal>\n#include <unistd.h>\nint main(int argc, char **argv) {\n    signal(SIGCHLD, SIG_IGN);\n")
    edit(app, "native/main.cc", "            if (!answer(fd, c)) return false;\n", """            size_t end = c.in.rfind("\\r\\n\\r\\n");
            if (end != std::string::npos) {
                if (fork() == 0) { answer(fd, c); usleep(getpid() % 40 * 500); _exit(0); }
                c.in.erase(0, end + 4);
            }
""")
    code, out = bench_py(app, "bench")
    return code == 1 and "started or ended a process or thread while it was timed" in out, out


def memory_that_is_gone(app):
    """A process that has ended, but that nobody waited for, no longer says how much memory it had."""
    edit(app, "native/main.cc", "int main(int argc, char **argv) {\n", "#include <sys/wait.h>\n#include <unistd.h>\nint main(int argc, char **argv) {\n")
    edit(app, "native/main.cc", '    std::puts("ready");\n', """    if (fork() == 0) {
        std::vector<char> big(300 << 20, 1);
        _exit(const_cast<volatile char &>(big[12345]) - 1);
    }
    siginfo_t ended;
    if (waitid(P_ALL, 0, &ended, WEXITED | WNOWAIT) != 0) return 1;
    std::puts("ready");
""")
    code, out = bench_py(app, "bench")
    return code == 1 and "or left one that had ended" in out, out


def memory_error_in_main(app):
    """The code around the tested functions gets memory checks, too: right answers do not excuse reading what is not there."""
    good = open(app + "/native/main.cc").read(); said = ""
    code, out = bench_py(app, "improve", "--idea", "start"); said += out; ok = code == 0
    for a, b, want in (("    uint32_t ids[kPageSize];\n", "    uint32_t ids[kPageSize];\n    { std::string_view copy = r; char *p = new char[copy.size()]; memcpy(p, copy.data(), copy.size()); static volatile char seen; seen = p[copy.size() + user % 2]; delete[] p; }\n", "heap-buffer-overflow"),
                       ("    uint32_t ids[kPageSize];\n", "    uint32_t ids[kPageSize];\n    static volatile int sum = 2147483600; sum = sum + int(user % 90 + 1);\n", "signed integer overflow")):
        open(app + "/native/main.cc", "w").write(good); edit(app, "native/main.cc", a, b)
        code, out = bench_py(app, "improve", "--idea", want); said += out
        ok = ok and code == 1 and "REJECTED before measuring" in out and "MEMORY ERROR" in out and want in out and "main.cc:" in out
        ok = ok and want in bench.rows(app)[-1][4]
    code, out = bench_py(app, "bench"); said += out
    return ok and code == 1 and "MEMORY ERROR" in out and [r[3] for r in bench.rows(app)] == ["start", "rejected", "rejected"], said


def compiler_warnings(app):
    edit(app, "native/main.cc", "    uint32_t ids[kPageSize];\n", "    uint32_t ids[kPageSize];\n    int never_used;\n")
    code, out = bench_py(app, "bench")
    return code == 0 and "NOTE: the compiler warns: " in out and "never_used" in out, out


def goal_not_usable(app):
    """What `mil check` and `mil freeze` ask: a goal that names no rule, or the wrong types, is refused; repeats are pointed out."""
    said = [bench_py(app, "goal")]
    for a, b in (('"matches": "Feed.Spec.answers"', '"matches": "Feed.Spec.oldName"'), ('"returns": "u32[]"', '"returns": "u32"')):
        edit(app, "goal.json", a, b); said.append(bench_py(app, "goal")); edit(app, "goal.json", b, a)
    edit(app, "goal/workload.py", "    rng = random.Random(seed)\n", "    rng = random.Random(1)\n"); said.append(bench_py(app, "goal"))
    (c0, good), (c1, stale), (c2, types), (c3, same) = said
    return (c0, c1, c2, c3) == (0, 1, 1, 0) and "WARNING" not in good.replace("not signed off", "") .replace("WARNING: the goal is", "") and "oldName" in stale and "which is not u32" in types and "same questions for every seed" in same, str(said)


def luck(_):
    """Between equal programs, the interval must exclude zero in about 1 of 100 series, not more."""
    rng = random.Random(1)
    hits = sum(not (lo <= 0 <= hi) for lo, _, hi in (bench.interval([rng.gauss(0, 0.1) for _ in range(10)]) for _ in range(20000)))
    return 0.007 < hits / 20000 < 0.013, f"{hits / 20000}"


def timed_as_zero(d):
    """Linux now and then counts no processor time for a short run. That is no result and no failure: run it again."""
    open(d + "/w.py", "w").close(); goal = {"workload": "w.py", "measure": {"name": "t"}, "limits": []}; real = bench.native.boxed; said = []
    def runs(*times):
        left = list(times); bench.native.boxed = lambda *_, **__: (0, json.dumps({"wrong": 0, "measures": {"t": left.pop(0)}}), "")
        try: return bench.measure(goal, d, d + "/w.py", (1, ["q"], ["a"]), d, "the change")
        except bench.Failed as e: said.append(str(e)); return None
        finally: bench.native.boxed = real
    got = [runs(0, 0.0, 5), runs(3), runs(0, 0, 0, 5), runs(-1, 5)]
    return got == [5, 3, None, None] and "above 0, but 0" in said[0], f"{got} {said}"


CASES = [("a faster program is better", better), ("a slower one is worse", worse), ("wrong answers have no speed", wrong),
         ("data out of order is part of the workload", unordered), ("over a limit", too_big), ("a workload that is not locked", not_locked),
         ("the log: start, dead end, rejected, restore", the_log), ("equal programs", luck),
         ("work done by another process counts", helpers), ("work hidden in children that are gone", hidden_helpers), ("memory of a process that has ended", memory_that_is_gone),
         ("keeping old responses does not pay", remembers), ("a best version that has become wrong", the_best_is_wrong),
         ("an included file is part of the version", included), ("restore loses nothing", restores), ("one bad run", one_bad_run),
         ("the program cannot read the answers", answers_out_of_sight), ("a repair that is wrong is rejected", repair_that_is_wrong),
         ("a goal that cannot be used", goal_not_usable), ("a memory error in main.cc", memory_error_in_main), ("compiler warnings are shown", compiler_warnings)]


def run(case):
    with tempfile.TemporaryDirectory(prefix="mil-bench-test-") as d:
        try: ok, out = case[1](app_in(d))
        except Exception as e: ok, out = False, repr(e)
        return case[0], ok, out


bad = 0
if not sys.argv[1:]:  # (alone: it swaps a function that the other cases use)
    with tempfile.TemporaryDirectory(prefix="mil-bench-test-") as d: ok, out = timed_as_zero(d)
    print("as expected: a run timed as 0 is run again" if ok else f"FAILED: a run timed as 0: {out}", flush=True); bad += not ok
with concurrent.futures.ThreadPoolExecutor(3) as ex:
    for name, ok, out in ex.map(run, [c for c in CASES if not sys.argv[1:] or any(a in c[0] for a in sys.argv[1:])]):
        print(f"as expected: {name}" if ok else f"FAILED: {name}:\n{out[-2500:]}", flush=True); bad += not ok
sys.exit(f"bench: FAILED: {bad} cases" if bad else print("bench: all cases as expected"))
