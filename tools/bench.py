#!/usr/bin/env python3
"""tools/bench.py: is the changed program better, by the goal the user signed?

`goal.json`, locked with the spec, says what better means:

    {"goal": "Answer feed requests with as little processor time as possible",
     "measure": {"name": "cpu_us_per_request", "better": "lower"},
     "limits": [{"name": "peak_memory_mb", "max": 64}],
     "workload": "goal/workload.py",
     "answers": {"matches": "Feed.Spec.answer", "module": "Feed.Spec.Model", "args": ["u8[]"], "returns": "u8[]"},
     "rounds": 12, "min_gain_percent": 2, "machine": "Intel(R) Core(TM) Ultra 9 288V"}

The workload is locked too. It is called in two ways, in the sandbox:
    workload.py inputs <seed>                       prints the arguments for `answers`, one call per line
    workload.py run <program> <inputs> <answers>    runs the program, compares every answer with the ones the Lean
                                                    definition gave, and prints {"wrong": 0, "measures": {...}}.
                                                    <inputs> and <answers> can be read once, so that the program
                                                    cannot read them: read all of both before you start the program
`native/program.json` says how the program is built: {"name": "feedd", "sources": ["main.cc"], "flags": ["-O3"], "libs": []}

    bench.py bench <app> [--against DIR]     compare the working files with the best version so far (or DIR)
    bench.py improve <app> --idea "..."      the same, then keep or reject the change, and write that to IMPROVEMENTS.md
             [--correct]  this change repairs an error: if it passes every test, it is the best version, however fast
    bench.py audit <app> --out DIR           right answers and within the limits? Leaves the program in DIR
    bench.py goal <app>                      can the goal be used as it stands? (`mil check` and `mil freeze` ask this)
    bench.py restore <app>                   put the best version back (all of native/ is saved in .mil/before-restore/ first)

Every version that was tried stays in .mil/versions/<version>, and nothing there is overwritten.

Before anything is measured, the workload runs once with the whole program built with memory checks (address and undefined
behavior), so that `main.cc` gets them too and not only the functions in native.json. Limits do not count in that run.

Each round gives both versions the same new inputs, in random order. The verdict is about the ratio between the two,
with its 99% interval over the rounds. A change is kept only if a second, independent series agrees, because whoever
tries many ideas will see some of them win by luck. Speed is measured, on this machine and this workload. Nothing
here proves it.
"""
import argparse, concurrent.futures, datetime, hashlib, json, math, os, random, re, shutil, statistics, subprocess, sys, tempfile, threading

HERE = os.path.dirname(os.path.realpath(__file__)); sys.path.insert(0, HERE)
import native
from native import Failed, need

LOG = "IMPROVEMENTS.md"
FOUND = "memory-error"  # the files in which the sanitizers say what they found
NOT_BUILT = (".py", ".md", ".txt", "/native.json", "/mil_native.h")  # tests and notes: neither compiled nor part of the version
STANDS = ("start", "kept", "correction")  # the verdicts after which a version is the best one
HEAD = """# Improvements tried

Written by `mil improve`. Read it before you try something: an idea marked "dead end" was measured and did not help.
"Small gain" means real, but less than the goal asks for. "Inconclusive" means that the noise hid any difference there may be.

| # | Date | Idea | Verdict | Result | Version |
|---|---|---|---|---|---|
"""
# Student's t, 99% two-sided, by degrees of freedom
T99 = {4: 4.604, 5: 4.032, 6: 3.707, 7: 3.499, 8: 3.355, 9: 3.250, 10: 3.169, 11: 3.106, 12: 3.055, 13: 3.012, 14: 2.977, 15: 2.947,
       16: 2.921, 17: 2.898, 18: 2.878, 19: 2.861, 24: 2.797, 29: 2.756, 39: 2.708, 59: 2.660}


OLD = "the version so far"


class Wrong(Failed): """Wrong answers."""
class Over(Failed): """Right answers, but over a limit."""


def load_goal(app):
    f = os.path.join(app, "goal.json")
    need(os.path.isfile(f), f"{f} does not exist: say first what better means (docs/OPTIMIZE.md)")
    g = json.load(open(f, encoding="utf-8"))
    known = {"goal", "measure", "limits", "workload", "answers", "rounds", "min_gain_percent", "machine"}
    need(set(g) <= known, f"goal.json: unknown field {sorted(set(g) - known)}")
    for k in ("goal", "measure", "workload", "answers"): need(k in g, f"goal.json: `{k}` is missing")
    need(set(g["measure"]) == {"name", "better"} and g["measure"]["better"] in ("lower", "higher"), 'goal.json: measure: expected {"name": ..., "better": "lower" or "higher"}')
    for l in g.setdefault("limits", []): need("name" in l and set(l) <= {"name", "max", "min"} and len(l) >= 2, "goal.json: limits: expected {\"name\": ..., \"max\": ...}")
    need(5 <= g.setdefault("rounds", 12) <= 60, "goal.json: rounds: expected 5 to 60")
    need(0.1 <= g.setdefault("min_gain_percent", 2) <= 50, "goal.json: min_gain_percent: expected 0.1 to 50")
    a = g["answers"]
    need(set(a) == {"matches", "module", "args", "returns"} and native.LEAN.fullmatch(a["matches"]) and native.LEAN.fullmatch(a["module"]), "goal.json: answers: expected matches, module, args and returns")
    files, frozen = native.locked(app)
    for x in ("goal.json", g["workload"]):
        need(x in files, f"{x} is not in mil.json's lock_files{' as it was signed off' if frozen else ''}. Whoever can change the goal can win without a better program")
        need(os.path.isfile(os.path.join(app, x)) and not os.path.islink(os.path.join(app, x)), f"{x} is not a file")
    return g, frozen


# ---------------------------------------------------------------- versions of the program

def program(folder):
    f = os.path.join(folder, "native", "program.json")
    need(os.path.isfile(f), f"{f} does not exist: it says how the program is built")
    p = json.load(open(f, encoding="utf-8"))
    need(set(p) <= {"name", "sources", "flags", "libs"} and "name" in p and "sources" in p, "program.json: expected name, sources, flags and libs")
    need(native.NAME.fullmatch(p["name"]), "program.json: name: letters, digits and _ only")
    for s in p["sources"]: need(re.fullmatch(r"[\w.-]+\.(c|cc|cpp|cxx)", s) and os.path.isfile(os.path.join(folder, "native", s)), f"program.json: {s} is not a .c, .cc, .cpp or .cxx file in native/")
    for x in p.setdefault("flags", ["-O2"]): need(native.FLAG.fullmatch(x), f"program.json: flag {x} is not allowed")
    for x in p.setdefault("libs", []): need(re.fullmatch(r"\w+", x), f"program.json: library {x}")
    return p


def built_from(folder): return [f for f in files_of(folder) if not f.endswith(NOT_BUILT)]


def version(folder):
    """The hash of what the program is built from: every file that the compiler can see (`compile_program` copies no
    other). New tests for its parts do not make it another program."""
    h = hashlib.sha256()
    for f in built_from(folder): h.update(f.encode() + b"\0" + hashlib.sha256(open(os.path.join(folder, f), "rb").read()).digest())
    return h.hexdigest()[:12]


def files_of(folder):
    out = []
    for d, dirs, fs in os.walk(os.path.join(folder, "native")):
        dirs[:] = sorted(x for x in dirs if x not in ("__pycache__",) and not x.startswith("."))
        for f in sorted(fs):
            p = os.path.join(d, f)
            need(not os.path.islink(p), f"{p} is a link")
            out.append(os.path.relpath(p, folder))
    return out


def copy(files, a, b):
    for f in files: os.makedirs(os.path.dirname(os.path.join(b, f)), exist_ok=True); shutil.copy2(os.path.join(a, f), os.path.join(b, f))


def unused(path):
    n = 1
    while os.path.lexists(f"{path}-{n}"): n += 1
    return f"{path}-{n}"


def stored(app, v):
    """Where version `v` is, or None. (.mil/best and .mil/tried are from before versions were kept by name.)"""
    for d in (f"versions/{v}", "best", f"tried/{v}"):
        d = os.path.join(app, ".mil", d)
        if os.path.isdir(os.path.join(d, "native")) and version(d) == v: return d
    return None


def store(app):
    """Keep the working files under the name of their version. Nothing stored is ever overwritten."""
    v = version(app); d = stored(app, v)
    if d: return d
    d = os.path.join(app, ".mil", "versions", v)
    if os.path.lexists(d): os.rename(d, unused(d + ".damaged"))
    os.makedirs(os.path.dirname(d), exist_ok=True)
    tmp = tempfile.mkdtemp(dir=os.path.dirname(d), prefix=".new-")
    copy(files_of(app), app, tmp); os.rename(tmp, d)
    return d


def compile_program(folder, tmp, what, checked=False):
    p = program(folder); extra = native.SANITIZE if checked else []
    d = tempfile.mkdtemp(dir=tmp)
    copy(built_from(folder), folder, d)
    work, objs = os.path.join(d, "native"), []
    parts = os.path.join(folder, "native", "native.json")  # the prototypes come from here, whatever mil_native.h says
    if os.path.isfile(parts): open(os.path.join(work, "mil_native.h"), "w").write(native.header(native.load(parts)[1]))
    cxx = any(not s.endswith(".c") for s in p["sources"])
    build = lambda s: native.boxed(["gcc" if s.endswith(".c") else "g++", "-c", *p["flags"], *extra, "-Wall", s, "-o", s + ".o"], work, True, timeout=300)
    with concurrent.futures.ThreadPoolExecutor(4) as ex:
        for s, (code, _, err) in zip(p["sources"], ex.map(build, p["sources"])):
            need(code == 0, f"{what}: {s} does not compile:\n{err[:3000]}"); objs.append(s + ".o")
            if not checked and what != OLD:
                said = [l for l in err.split("\n") if "warning: " in l]
                for l in said[:5]: print(f"NOTE: the compiler warns: {native.short(l, 300)}")
                if len(said) > 5: print(f"NOTE: the compiler warns {len(said) - 5} more times about {s}")
    # (linked statically, both sanitizers write to the file that `ask_program` names; apart, the one for undefined behavior does not)
    for static in ([["-static-libasan", "-static-libubsan"], []] if checked else [[]]):
        code, _, err = native.boxed(["g++" if cxx else "gcc", *p["flags"], *extra, *static, *objs, *["-l" + x for x in p["libs"]], "-o", p["name"]], work, True, timeout=300)
        if code == 0: break
    need(code == 0, f"{what}: does not link:\n{err[:3000]}")
    return os.path.join(work, p["name"])


# ---------------------------------------------------------------- measuring

def last_json(out):
    for l in reversed(out.strip().split("\n")):
        if l.startswith("{"): return json.loads(l)
    return None


def typed(goal, line, answer):
    """The question and its answer have the types that goal.json says."""
    a = goal["answers"]
    def ok(text, t):
        try: x = json.loads(text)
        except ValueError: return False
        each = lambda v: type(v) is int and native.RANGE[t.removesuffix("[]")][0] <= v <= native.RANGE[t.removesuffix("[]")][1]
        return isinstance(x, list) and all(map(each, x)) if t.endswith("[]") else type(x) is bool or each(x) if t == "bool" else each(x)
    words = line.split(" ")
    need(len(words) == len(a["args"]) and all(map(ok, words, a["args"])), f"the workload's `inputs` printed {native.short(line)!r}, which is not {' '.join(a['args'])} as goal.json's `answers` says: one line for each question, one space between arguments, arrays as [1,2] without spaces")
    need(ok(answer, a["returns"]), f"goal.json: answers: {a['matches']} gave {native.short(answer)}, which is not {a['returns']}")


def usable(goal, app, tmp):
    """Before the goal is signed: the rule it names exists and answers the workload's questions, and these are new each time."""
    one, two = prepare(goal, app, 2, tmp)
    lines = one[1]
    if set(lines) == set(two[1]): print("WARNING: the workload asks the same questions for every seed, so a program that knows the answers beforehand looks fast. Use the seed")
    if len(lines) - len(set(lines)) > len(lines) / 10: print(f"WARNING: the workload repeats itself: {len(lines)} questions, {len(set(lines))} different ones. A program that keeps old answers looks fast on it")
    print(f"goal: {goal['answers']['matches']} answers the workload's questions ({len(lines)} a round). Not checked: that the workload is like real use")


def prepare(goal, app, rounds, tmp):
    """For every round, new inputs and the answers of the Lean definition."""
    script = os.path.join(app, goal["workload"])
    seeds = [random.SystemRandom().randrange(10**9) for _ in range(rounds)]
    all_lines, sizes = [], []
    d = tempfile.mkdtemp(dir=tmp); shutil.copy2(script, os.path.join(d, "workload.py"))
    for s in seeds:
        code, out, err = native.boxed(["python3", "-I", "workload.py", "inputs", str(s)], d, timeout=300)
        need(code == 0 and out.strip(), f"the workload gave no inputs (seed {s}): {err[-1500:]}")
        lines = out.rstrip("\n").split("\n"); all_lines += lines; sizes.append(len(lines))
    # the definition is slow, and each line is a question of its own: ask up to four processes at once
    step = -(-len(all_lines) // 4)
    with concurrent.futures.ThreadPoolExecutor(4) as ex:
        parts = list(ex.map(lambda i: native.ask_lean({"name": "answers", **goal["answers"]}, app, all_lines[i:i + step], tmp), range(0, len(all_lines), step)))
    where, answers = parts[0][0], [x for _, a in parts for x in a]
    files, _ = native.locked(app)
    need(where.replace(".", "/") + ".lean" in files, f"goal.json: {goal['answers']['matches']} is defined in {where}, which the sign-off does not cover")
    for l, x in zip(all_lines, answers): typed(goal, l, x)
    need(len(set(answers)) > 1, "goal.json: every right answer is the same, so a wrong program could not be told from a right one")
    out, at = [], 0
    for s, n in zip(seeds, sizes): out.append((s, all_lines[at:at + n], answers[at:at + n])); at += n
    return out


def ask_program(goal, app, binary, batch, tmp, what, checked=False):
    """Run the workload once on the program. What it measured, or Wrong."""
    seed, lines, answers = batch
    d = tempfile.mkdtemp(dir=tmp)
    shutil.copy2(os.path.join(app, goal["workload"]), os.path.join(d, "workload.py")); shutil.copy2(binary, os.path.join(d, "program"))
    # through pipes, which are empty once the workload has read them: the program can see the workload's files, and could
    # work out the timed answers before the clock starts
    def pipe(text):
        end, start = os.pipe()
        def give():
            try:
                with open(start, "wb") as o: o.write(("\n".join(text) + "\n").encode())
            except BrokenPipeError: pass
        giver = threading.Thread(target=give, daemon=True); giver.start()
        return open(end, "rb"), giver
    (questions, one), (right, two) = pipe(lines), pipe(answers)
    try:
        with questions, right:
            # (the checks write what they find to a file: a workload may not show what the program said, or expect it to fail)
            env = [(k, f"detect_leaks=0:allocator_may_return_null=1:exitcode=99:log_path=/work/{FOUND}") for k in ("ASAN_OPTIONS", "UBSAN_OPTIONS")] if checked else []
            code, out, err = native.boxed(["python3", "-I", "workload.py", "run", "/work/program", f"/dev/fd/{questions.fileno()}", "/dev/stdin"], d, checked, stdin=right, timeout=600, fds=(questions.fileno(),), env=env)
        found = [open(os.path.join(d, f), errors="replace").read(20000) for f in sorted(os.listdir(d)) if f.startswith(FOUND) and os.path.isfile(os.path.join(d, f)) and not os.path.islink(os.path.join(d, f))]
    finally: one.join(); two.join(); shutil.rmtree(d, ignore_errors=True)
    if checked and not found and "runtime error: " in err: found = [next(l for l in err.split("\n") if "runtime error: " in l)]
    if found: raise Wrong(f"{what}: MEMORY ERROR in the whole program, on the workload's input (seed {seed}): {memory_error(found[0])}\nA wrong program has no speed.")
    r = last_json(out)
    need(code == 0 and r is not None, f"{what}: the workload failed (seed {seed}): {'took more than 600 s' if code is None else err[-1500:]}")
    if r.get("wrong") != 0: raise Wrong(f"{what}: WRONG ANSWERS (seed {seed}): {native.short(str(r.get('why', r.get('wrong'))))}\nA wrong program has no speed.")
    return r["measures"]


def memory_error(text):
    """What the sanitizer found, and the first line of the app's own code it names."""
    ls = [l.strip() for l in text.split("\n")]
    what = next((l for l in ls if "ERROR: " in l or "runtime error: " in l), ls[0] if ls else "")
    where = next((m[1] for l in ls for m in [re.search(r"\s(?:/work/)?([\w.-]+\.(?:c|cc|cpp|cxx|h|hh|hpp|hxx|inc):\d+)", l)] if m and l.startswith("#")), None)
    return re.sub(r"==\d+==", "", re.sub(r" (on address|at pc|for size) .*", "", what)) + (f", in {where}" if where and where not in what else "")


def whole(goal, app, folder, batch, tmp, what):
    """The workload once more, with the whole program built with memory checks. Its speed and memory say nothing then."""
    native.progress("step", "memory")
    ask_program(goal, app, compile_program(folder, tmp, what, checked=True), batch, tmp, what, checked=True)


def measure(goal, app, binary, batch, tmp, what, tries=3):
    seed = batch[0]; m = ask_program(goal, app, binary, batch, tmp, what); n = goal["measure"]["name"]
    if m.get(n) == 0 and tries > 1:  # on a busy machine Linux now and then counts no processor time for a run of a few milliseconds
        print(f"NOTE: {what}: this run was timed as 0. Running it again", flush=True)
        return measure(goal, app, binary, batch, tmp, what, tries - 1)
    need(isinstance(m.get(n), (int, float)) and m[n] > 0 and math.isfinite(m[n]), f"{what}: the workload reported no {n} above 0, but {m.get(n)!r}")
    for l in goal["limits"]:
        need(isinstance(m.get(l["name"]), (int, float)), f"{what}: the workload reported no {l['name']}")
        if not l.get("min", -math.inf) <= m[l["name"]] <= l.get("max", math.inf): raise Over(f"{what}: over the limit: {l['name']} is {m[l['name']]:.4g} ({json.dumps(l)})")
    return m[n]


def measure_old(goal, app, binary, batch, tmp):
    """The version so far was tested before it was kept. So one bad run (a busy machine, a limit just missed) does not
    count against it: only wrong answers, or failing three times on the same inputs."""
    for left in (2, 1, 0):
        try: return measure(goal, app, binary, batch, tmp, OLD)
        except Wrong: raise
        except Failed as e:
            if not left: raise
            print(f"NOTE: {str(e).splitlines()[0]}. Trying the same inputs again", flush=True)


def measure_new(goal, app, binary, batch, tmp, what="the change"):
    """A wrong answer or a crash rejects the change at once; a limit, when it is missed in two of three runs."""
    missed = 0
    for _ in range(3):
        try: return measure(goal, app, binary, batch, tmp, what)
        except Over as e:
            missed += 1
            if missed == 2: raise
            print(f"NOTE: {e}. Trying the same inputs again", flush=True)


def interval(logs):
    n = len(logs); mid = statistics.fmean(logs)
    t = T99[max(k for k in T99 if k <= n - 1)]
    half = t * statistics.stdev(logs) / math.sqrt(n)
    return mid - half, mid, mid + half


def compare(goal, app, old, new, tmp):
    """By how many percent the measure got better: (low, middle, high) with 99% confidence; and both values in words."""
    batches = prepare(goal, app, goal["rounds"], tmp)
    logs, olds, news = [], [], []
    for b in batches[:1]:  # (a first round that is not counted: caches, page tables, processor speed)
        measure_old(goal, app, old, b, tmp); measure_new(goal, app, new, b, tmp)
    for k, b in enumerate(batches):
        native.progress("at", k, len(batches), "rounds"); r = {}
        for k in random.sample("on", 2):
            r[k] = measure_old(goal, app, old, b, tmp) if k == "o" else measure_new(goal, app, new, b, tmp)
        olds.append(r["o"]); news.append(r["n"])
        gain = math.log(r["o"] / r["n"]) if goal["measure"]["better"] == "lower" else math.log(r["n"] / r["o"])
        logs.append(gain)
    lower = goal["measure"]["better"] == "lower"
    percent = lambda x: 100 * (1 - math.exp(-x) if lower else math.exp(x) - 1)
    a, b, c = interval(logs); lo, mid, hi = map(percent, (a, b, c))
    typical = lambda l: math.exp(statistics.fmean(map(math.log, l)))  # so that the change between the two is `mid`
    return lo, mid, hi, percent(c - b), f"{goal['measure']['name']} {typical(olds):.4g} to {typical(news):.4g}"


def verdict(goal, r):
    lo, mid, hi, visible, change = r; least = goal["min_gain_percent"]
    way = -1 if goal["measure"]["better"] == "lower" else 1  # shown as the change of the measure itself
    a, b = sorted((way * lo, way * hi))
    text = f"{change}: {way * mid:+.1f}% (99% interval {a:+.1f}% to {b:+.1f}%)"
    if lo > 0 and mid >= least: return "better", text
    if hi < 0: return "worse", text
    if mid >= least: return "unclear", text + f": inconclusive. With this much noise, only a gain above about {visible:.0f}% would have shown"
    if lo > 0: return "small", text + f": a real gain, but below the {least}% you asked for"
    return "none", text + f": no clear difference (a gain above about {visible:.0f}% would have shown)"


# ---------------------------------------------------------------- the log

def rows(app):
    f = os.path.join(app, LOG)
    if not os.path.isfile(f): return []
    return [[c.strip() for c in l.strip().strip("|").split("|")] for l in open(f, encoding="utf-8") if re.match(r"\| \d+ \|", l)]


def add_row(app, idea, what, result, v):
    f = os.path.join(app, LOG)
    if not os.path.isfile(f): open(f, "w", encoding="utf-8").write(HEAD)
    clean = lambda s: re.sub(r"\s+", " ", s.replace("|", "/")).strip()
    n = len(rows(app)) + 1
    with open(f, "a", encoding="utf-8") as o: o.write(f"| {n} | {datetime.date.today()} | {clean(idea)} | {what} | {clean(result)} | {v} |\n")
    return n


def best(app):
    """The best version so far: the last one the log says was kept."""
    kept = [r for r in rows(app) if r[3] in STANDS]
    if not kept: return None
    want = kept[-1][5]; d = stored(app, want)
    if d: return d
    if version(app) == want: return store(app)  # (a fresh clone)
    raise Failed(f"the best version, {want}, is in neither .mil/versions nor the working files. Check out the commit whose {LOG} ends with it, and run `mil bench` there once")


def restore(app):
    b = best(app); need(b, "nothing was kept yet")
    if version(app) == version(b): print("the working files are the best version already"); return
    saved = unused(os.path.join(app, ".mil", "before-restore", str(datetime.date.today())))
    copy(files_of(app), app, saved)
    good = built_from(b); copy(good, b, app)
    for f in built_from(app):
        if f not in good: os.remove(os.path.join(app, f))
    said, parts = "Your tests and notes stay as they are", "native/native.json"
    if os.path.isfile(os.path.join(app, parts)):
        try: native.load(os.path.join(app, parts))
        except (Failed, KeyError, ValueError, TypeError):  # it lists a file that only the other version had
            if os.path.isfile(os.path.join(b, parts)): copy([parts], b, app); said = "So is native.json, which named files that only the other version has. Your other tests and notes stay as they are"
            else: said = "native.json names files that only the other version has: correct it"
    print(f"the program in native/ is version {version(app)} again. {said}. All of native/ as it was is in {saved}")


def machine(goal):
    m = next((l.split(":", 1)[1].strip() for l in open("/proc/cpuinfo") if l.startswith("model name")), "unknown")
    if goal.get("machine") not in (None, m): print(f"WARNING: the goal was signed for {goal['machine']}; this is {m}")
    return m


def main():
    a = argparse.ArgumentParser(); a.add_argument("mode", choices=["bench", "improve", "restore", "audit", "goal"]); a.add_argument("app")
    a.add_argument("--idea"); a.add_argument("--against"); a.add_argument("--out"); a.add_argument("--correct", action="store_true"); a = a.parse_args()
    app = os.path.abspath(a.app); sys.stdout.reconfigure(line_buffering=True)
    try:
        with tempfile.TemporaryDirectory(prefix="mil-bench-") as tmp:
            if a.mode == "restore":
                restore(app); return
            goal, frozen = load_goal(app)
            if a.mode == "goal": usable(goal, app, tmp); return
            if a.mode != "audit": machine(goal)
            if not frozen: print("WARNING: the goal is not signed off (no spec.lock)")
            v = version(app)
            if a.mode == "audit":  # of the clean copy: right answers, within the limits, and which version this is
                b = compile_program(app, tmp, "the program")
                batches = prepare(goal, app, 5, tmp); whole(goal, app, app, batches[0], tmp, "the program")
                r = [measure_new(goal, app, b, x, tmp, "the program") for x in batches]
                os.makedirs(a.out, exist_ok=True); shutil.copy2(b, a.out)
                kept = [x for x in rows(app) if x[3] in STANDS]
                state = "never compared with another" if not kept else f"idea {kept[-1][0]} in {LOG}" if kept[-1][5] == v else f"NOT the version kept last ({kept[-1][5]})"
                asked = [l for x in batches for l in x[1]]
                size = f" (the longest array in one: {max(map(native.longest, asked))} elements)" if any(t.endswith("[]") for t in goal["answers"]["args"]) else ""
                print(f"tested, not proven: the whole program {os.path.basename(b)}, with the code around the functions above: right on the workload only, {len(asked)} questions{size}, one round of them with memory checks. No other input was tried on it, and no bugs were planted in that code")
                print(f"measured, not proven: {os.path.basename(b)} version {v} ({state}): {goal['measure']['name']} {statistics.median(r):.4g} on {machine(goal)}"); return
            def reject(e, when=""):
                store(app); n = add_row(app, a.idea, "rejected", native.short("; ".join(l.strip() for l in str(e).strip().split("\n") if "has no speed" not in l).removeprefix("the change: "), 400), version(app))
                print(f"idea {n} REJECTED{when}: {e}", file=sys.stderr); sys.exit(1)
            if a.mode == "improve":
                need(a.idea and a.idea.strip(), "say what the idea is, for the log")
                if version(app) in [x[5] for x in rows(app)] and best(app) and version(best(app)) != v:
                    print(f"NOTE: exactly this version was tried before: see {LOG}")
                if os.path.isfile(os.path.join(app, "native", "native.json")):
                    with tempfile.TemporaryFile("w+") as err:
                        p = subprocess.Popen([sys.executable, "-I", os.path.join(HERE, "native.py"), "--app", app, os.path.join(app, "native", "native.json")], stdout=subprocess.PIPE, stderr=err, text=True)
                        for l in p.stdout: print(l, end="", flush=True)
                        p.wait(); err.seek(0); why = err.read().strip()
                    if p.returncode not in (0, 3): raise Failed("the change could not be tested, so nothing was logged: " + why)
                    if p.returncode == 3: reject(why, " before measuring")
                    v = version(app)  # (native.py may have written mil_native.h)
            native.progress("step", "answers")
            new = compile_program(app, tmp, "the change")
            against = os.path.abspath(a.against) if a.against else best(app)
            if against is None or version(against) != v:
                try: whole(goal, app, app, prepare(goal, app, 1, tmp)[0], tmp, "the change" if against else "the program")
                except Wrong as e:
                    if a.mode == "improve" and against: reject(e, " before measuring")
                    raise
                native.progress("step", "answers")
            if against is None:
                r = [measure_new(goal, app, new, b, tmp, "the program") for b in prepare(goal, app, 5, tmp)]
                text = f"{goal['measure']['name']} {statistics.median(r):.4g}"
                print(f"all answers right; {text} (from {min(r):.4g} to {max(r):.4g} in 5 rounds)")
                if a.mode == "improve":
                    store(app); add_row(app, a.idea, "start", text, v); print(f"version {v} is the one to beat")
                return
            if version(against) == v: print("nothing changed in native/ since that version, so there is nothing to compare"); sys.exit(1 if a.mode == "improve" else 0)
            def accept(what, text):
                store(app); n = add_row(app, a.idea, what, text, v); print(f"idea {n}: {what}: {text}. Version {v} is the one to beat now")
            if a.mode == "improve":
                # does the best version still meet the goal? The spec, the workload or the limits may have changed
                tests = prepare(goal, app, 5, tmp)
                try:
                    old = compile_program(against, tmp, OLD)
                    for b in tests: measure_old(goal, app, old, b, tmp)
                    broken = None
                except Failed as e: broken = str(e).split("\n")[0]
                if broken or a.correct:
                    try: r = [measure_new(goal, app, new, b, tmp) for b in tests]
                    except (Wrong, Over) as e: reject(e)
                    text = f"{goal['measure']['name']} {statistics.median(r):.4g}"
                    accept("start" if broken else "correction", f"{text}; {broken}" if broken else text); return
            old = compile_program(against, tmp, OLD)
            try:
                native.progress("step", "measure"); r = compare(goal, app, old, new, tmp); what, text = verdict(goal, r)
                if a.mode == "improve" and what == "better":
                    print(f"{text}. Measuring again, to rule out luck", flush=True)
                    native.progress("step", "again"); what, text = verdict(goal, compare(goal, app, old, new, tmp))
                    if what != "better": what = "unclear"; text = "the first series won, the second did not: " + text
            except (Wrong, Over) as e:
                if a.mode == "improve" and str(e).startswith("the change: "): reject(e)
                raise
            if a.mode == "bench": print(f"{what}: {text}"); return
            label = {"better": "kept", "unclear": "inconclusive", "small": "small gain", "worse": "dead end", "none": "dead end"}[what]
            store(app)
            n = add_row(app, a.idea, label, text, v)
            if label == "kept": print(f"idea {n} KEPT: {text}")
            else:
                print(f"idea {n}: {label}: {text}. `mil improve --restore` puts the best version back; this one stays in .mil/versions/{v}"); sys.exit(1)
    except (Failed, KeyError, ValueError, TypeError, OSError) as e:
        print(f"mil {a.mode}: FAILED: {e}", file=sys.stderr); sys.exit(1)


if __name__ == "__main__": main()
