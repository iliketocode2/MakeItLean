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
                                                    definition gave, and prints {"wrong": 0, "measures": {...}}
`native/program.json` says how the program is built: {"name": "feedd", "sources": ["main.cc"], "flags": ["-O3"], "libs": []}

    bench.py bench <app> [--against DIR]     compare the working files with the best version so far (or DIR)
    bench.py improve <app> --idea "..."      the same, then keep or reject the change, and write that to IMPROVEMENTS.md
             [--correct]  this change repairs an error: if it passes every test, it is the best version, however fast
    bench.py audit <app> --out DIR           right answers and within the limits? Leaves the program in DIR
    bench.py restore <app>                   put the best version back (the rejected one stays in .mil/tried/)

Each round gives both versions the same new inputs, in random order. The verdict is about the ratio between the two,
with its 99% interval over the rounds. A change is kept only if a second, independent series agrees, because whoever
tries many ideas will see some of them win by luck. Speed is measured, on this machine and this workload. Nothing
here proves it.
"""
import argparse, concurrent.futures, datetime, hashlib, json, math, os, random, re, shutil, statistics, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.realpath(__file__)); sys.path.insert(0, HERE)
import native
from native import Failed, need

LOG = "IMPROVEMENTS.md"
STANDS = ("start", "kept", "correction")  # the verdicts after which a version is the best one
HEAD = """# Improvements tried

Written by `mil improve`. Read it before you try something: an idea marked "dead end" was measured and did not help.
"Promising" means that the gain was too small or too uncertain to keep.

| # | Date | Idea | Verdict | Result | Version |
|---|---|---|---|---|---|
"""
# Student's t, 99% two-sided, by degrees of freedom
T99 = {4: 4.604, 5: 4.032, 6: 3.707, 7: 3.499, 8: 3.355, 9: 3.250, 10: 3.169, 11: 3.106, 12: 3.055, 13: 3.012, 14: 2.977, 15: 2.947,
       16: 2.921, 17: 2.898, 18: 2.878, 19: 2.861, 24: 2.797, 29: 2.756, 39: 2.708, 59: 2.660}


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
    for s in p["sources"]: need(re.fullmatch(r"[\w.-]+\.(c|cc|cpp)", s) and os.path.isfile(os.path.join(folder, "native", s)), f"program.json: {s} is not a .c, .cc or .cpp file in native/")
    for x in p.setdefault("flags", ["-O2"]): need(native.FLAG.fullmatch(x), f"program.json: flag {x} is not allowed")
    for x in p.setdefault("libs", []): need(re.fullmatch(r"\w+", x), f"program.json: library {x}")
    return p


def version(folder):
    """The hash of what the program is built from. New tests for its parts do not make it another program."""
    h = hashlib.sha256()
    for f in files_of(folder):
        if f.endswith((".c", ".cc", ".cpp", ".h", ".hh", "/program.json")) and not f.endswith("/mil_native.h"):
            h.update(f.encode() + b"\0" + hashlib.sha256(open(os.path.join(folder, f), "rb").read()).digest())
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


def snapshot(app, to):
    tmp = to + ".new"; shutil.rmtree(tmp, ignore_errors=True)
    for f in files_of(app):
        os.makedirs(os.path.dirname(os.path.join(tmp, f)), exist_ok=True); shutil.copy2(os.path.join(app, f), os.path.join(tmp, f))
    if os.path.isdir(to): shutil.rmtree(to)
    os.makedirs(os.path.dirname(to), exist_ok=True); os.rename(tmp, to)


def compile_program(folder, tmp, what):
    p = program(folder)
    d = tempfile.mkdtemp(dir=tmp)
    for f in files_of(folder): os.makedirs(os.path.dirname(os.path.join(d, f)), exist_ok=True); shutil.copy2(os.path.join(folder, f), os.path.join(d, f))
    work, objs = os.path.join(d, "native"), []
    cxx = any(not s.endswith(".c") for s in p["sources"])
    build = lambda s: native.boxed(["gcc" if s.endswith(".c") else "g++", "-c", *p["flags"], "-Wall", s, "-o", s + ".o"], work, True, timeout=300)
    with concurrent.futures.ThreadPoolExecutor(4) as ex:
        for s, (code, _, err) in zip(p["sources"], ex.map(build, p["sources"])):
            need(code == 0, f"{what}: {s} does not compile:\n{err[:3000]}"); objs.append(s + ".o")
    code, _, err = native.boxed(["g++" if cxx else "gcc", *p["flags"], *objs, *["-l" + x for x in p["libs"]], "-o", p["name"]], work, True, timeout=300)
    need(code == 0, f"{what}: does not link:\n{err[:3000]}")
    return os.path.join(work, p["name"])


# ---------------------------------------------------------------- measuring

def last_json(out):
    for l in reversed(out.strip().split("\n")):
        if l.startswith("{"): return json.loads(l)
    return None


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
    need(len(set(answers)) > 1, "goal.json: every right answer is the same, so a wrong program could not be told from a right one")
    out, at = [], 0
    for s, n in zip(seeds, sizes): out.append((s, all_lines[at:at + n], answers[at:at + n])); at += n
    return out


def measure(goal, app, binary, batch, tmp, what):
    seed, lines, answers = batch
    d = tempfile.mkdtemp(dir=tmp)
    shutil.copy2(os.path.join(app, goal["workload"]), os.path.join(d, "workload.py")); shutil.copy2(binary, os.path.join(d, "program"))
    open(os.path.join(d, "inputs"), "w").write("\n".join(lines) + "\n"); open(os.path.join(d, "answers"), "w").write("\n".join(answers) + "\n")
    try: code, out, err = native.boxed(["python3", "-I", "workload.py", "run", "/work/program", "/work/inputs", "/work/answers"], d, timeout=600)
    finally: shutil.rmtree(d, ignore_errors=True)
    r = last_json(out)
    need(code == 0 and r is not None, f"{what}: the workload failed (seed {seed}): {'took more than 600 s' if code is None else err[-1500:]}")
    need(r.get("wrong") == 0, f"{what}: WRONG ANSWERS (seed {seed}): {native.short(str(r.get('why', r.get('wrong'))))}\nA wrong program has no speed.")
    m = r["measures"]; n = goal["measure"]["name"]
    need(isinstance(m.get(n), (int, float)) and m[n] > 0 and math.isfinite(m[n]), f"{what}: the workload reported no {n}")
    for l in goal["limits"]:
        need(isinstance(m.get(l["name"]), (int, float)), f"{what}: the workload reported no {l['name']}")
        need(m[l["name"]] <= l.get("max", math.inf) and m[l["name"]] >= l.get("min", -math.inf), f"{what}: over the limit: {l['name']} is {m[l['name']]:.4g} ({json.dumps(l)})")
    return m[n]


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
        measure(goal, app, old, b, tmp, "the version so far"); measure(goal, app, new, b, tmp, "the change")
    for b in batches:
        r = {}
        for k in random.sample("on", 2):
            r[k] = measure(goal, app, old if k == "o" else new, b, tmp, "the version so far" if k == "o" else "the change")
        olds.append(r["o"]); news.append(r["n"])
        gain = math.log(r["o"] / r["n"]) if goal["measure"]["better"] == "lower" else math.log(r["n"] / r["o"])
        logs.append(gain)
    lower = goal["measure"]["better"] == "lower"
    lo, mid, hi = (100 * (1 - math.exp(-x) if lower else math.exp(x) - 1) for x in interval(logs))
    typical = lambda l: math.exp(statistics.fmean(map(math.log, l)))  # so that the change between the two is `mid`
    return lo, mid, hi, f"{goal['measure']['name']} {typical(olds):.4g} to {typical(news):.4g}"


def verdict(goal, r):
    lo, mid, hi, change = r; least = goal["min_gain_percent"]
    way = -1 if goal["measure"]["better"] == "lower" else 1  # shown as the change of the measure itself
    a, b = sorted((way * lo, way * hi))
    text = f"{change}: {way * mid:+.1f}% (99% interval {a:+.1f}% to {b:+.1f}%)"
    if lo > 0 and mid >= least: return "better", text
    if hi < 0: return "worse", text
    if mid >= least: return "unclear", text + ": the noise is larger than the gain"
    if lo > 0: return "small", text + f": a real gain, but below the {least}% you asked for"
    return "none", text + ": no clear difference"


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
    d = os.path.join(app, ".mil", "best"); kept = [r for r in rows(app) if r[3] in STANDS]
    if not kept: return None
    want = kept[-1][5]
    if version(app) == want: snapshot(app, d); return d  # (a fresh clone, or new tests for the same program)
    if os.path.isdir(d) and version(d) == want: return d
    raise Failed(f"the best version, {want}, is in neither .mil/best nor the working files. Check out the commit whose {LOG} ends with it, and run `mil bench` there once")


def machine(goal):
    m = next((l.split(":", 1)[1].strip() for l in open("/proc/cpuinfo") if l.startswith("model name")), "unknown")
    if goal.get("machine") not in (None, m): print(f"WARNING: the goal was signed for {goal['machine']}; this is {m}")
    return m


def main():
    a = argparse.ArgumentParser(); a.add_argument("mode", choices=["bench", "improve", "restore", "audit"]); a.add_argument("app")
    a.add_argument("--idea"); a.add_argument("--against"); a.add_argument("--out"); a.add_argument("--correct", action="store_true"); a = a.parse_args()
    app = os.path.abspath(a.app)
    try:
        with tempfile.TemporaryDirectory(prefix="mil-bench-") as tmp:
            if a.mode == "restore":
                b = best(app); need(b, "nothing was kept yet")
                now = version(app)
                if now == version(b): print("the working files are the best version already"); return
                t = os.path.join(app, ".mil", "tried", now); snapshot(app, t)
                for f in files_of(app): os.remove(os.path.join(app, f))
                for f in files_of(b): os.makedirs(os.path.dirname(os.path.join(app, f)), exist_ok=True); shutil.copy2(os.path.join(b, f), os.path.join(app, f))
                print(f"native/ is version {version(app)} again. What was there is in {t}"); return
            goal, frozen = load_goal(app)
            if a.mode != "audit": machine(goal)
            if not frozen: print("WARNING: the goal is not signed off (no spec.lock)")
            v = version(app)
            if a.mode == "audit":  # of the clean copy: right answers, within the limits, and which version this is
                b = compile_program(app, tmp, "the program")
                r = [measure(goal, app, b, x, tmp, "the program") for x in prepare(goal, app, 5, tmp)]
                os.makedirs(a.out, exist_ok=True); shutil.copy2(b, a.out)
                kept = [x for x in rows(app) if x[3] in STANDS]
                state = "never compared with another" if not kept else f"idea {kept[-1][0]} in {LOG}" if kept[-1][5] == v else f"NOT the version kept last ({kept[-1][5]})"
                print(f"measured, not proven: {os.path.basename(b)} version {v} ({state}): {goal['measure']['name']} {statistics.median(r):.4g} on {machine(goal)}"); return
            if a.mode == "improve":
                need(a.idea and a.idea.strip(), "say what the idea is, for the log")
                if version(app) in [x[5] for x in rows(app)] and best(app) and version(best(app)) != v:
                    print(f"NOTE: exactly this version was tried before: see {LOG}")
                if os.path.isfile(os.path.join(app, "native", "native.json")):
                    p = subprocess.run([sys.executable, "-I", os.path.join(HERE, "native.py"), "--app", app, os.path.join(app, "native", "native.json")], capture_output=True, text=True)
                    print(p.stdout, end="", flush=True)
                    if p.returncode not in (0, 3): raise Failed("the change could not be tested, so nothing was logged: " + p.stderr.strip())
                    if p.returncode == 3:
                        why = p.stderr.strip()
                        n = add_row(app, a.idea, "rejected", why.split("\n")[0], version(app)); snapshot(app, os.path.join(app, ".mil", "tried", version(app)))
                        print(f"idea {n} REJECTED before measuring: {why}", file=sys.stderr); sys.exit(1)
                    v = version(app)  # (native.py may have written mil_native.h)
            new = compile_program(app, tmp, "the change")
            against = os.path.abspath(a.against) if a.against else best(app)
            if against is None:
                r = [measure(goal, app, new, b, tmp, "the program") for b in prepare(goal, app, 5, tmp)]
                text = f"{goal['measure']['name']} {statistics.median(r):.4g}"
                print(f"all answers right; {text} (from {min(r):.4g} to {max(r):.4g} in 5 rounds)")
                if a.mode == "improve":
                    snapshot(app, os.path.join(app, ".mil", "best")); add_row(app, a.idea, "start", text, v); print(f"version {v} is the one to beat")
                return
            if version(against) == v: print("nothing changed in native/ since that version, so there is nothing to compare"); sys.exit(1 if a.mode == "improve" else 0)
            def accept(what, text):
                snapshot(app, os.path.join(app, ".mil", "best")); n = add_row(app, a.idea, what, text, v); print(f"idea {n}: {what}: {text}. Version {v} is the one to beat now")
            if a.mode == "improve":
                # does the best version still meet the goal? The spec, the workload or the limits may have changed
                tests = prepare(goal, app, 5, tmp)
                try:
                    old = compile_program(against, tmp, "the version so far")
                    for b in tests: measure(goal, app, old, b, tmp, "the version so far")
                    broken = None
                except Failed as e: broken = str(e).split("\n")[0]
                if broken or a.correct:
                    r = [measure(goal, app, new, b, tmp, "the change") for b in tests]
                    text = f"{goal['measure']['name']} {statistics.median(r):.4g}"
                    accept("start" if broken else "correction", f"{text}; {broken}" if broken else text); return
            old = compile_program(against, tmp, "the version so far")
            try:
                r = compare(goal, app, old, new, tmp); what, text = verdict(goal, r)
                if a.mode == "improve" and what == "better":
                    print(f"{text}. Measuring again, to rule out luck", flush=True)
                    what, text = verdict(goal, compare(goal, app, old, new, tmp))
                    if what != "better": what = "unclear"; text = "the first series won, the second did not: " + text
            except Failed as e:
                if a.mode == "improve" and str(e).startswith(("the change: WRONG", "the change: over")):
                    n = add_row(app, a.idea, "rejected", str(e).split("\n")[0][12:], v); snapshot(app, os.path.join(app, ".mil", "tried", v))
                    print(f"idea {n} REJECTED: {e}", file=sys.stderr); sys.exit(1)
                raise
            if a.mode == "bench": print(f"{what}: {text}"); return
            label = {"better": "kept", "unclear": "promising", "small": "promising", "worse": "dead end", "none": "dead end"}[what]
            snapshot(app, os.path.join(app, ".mil", "best" if label == "kept" else "tried/" + v))
            n = add_row(app, a.idea, label, text, v)
            if label == "kept": print(f"idea {n} KEPT: {text}")
            else:
                print(f"idea {n}: {label}: {text}. `mil improve --restore` puts the best version back; this one stays in .mil/tried/{v}"); sys.exit(1)
    except (Failed, KeyError, ValueError, TypeError, OSError) as e:
        print(f"mil {a.mode}: FAILED: {e}", file=sys.stderr); sys.exit(1)


if __name__ == "__main__": main()
