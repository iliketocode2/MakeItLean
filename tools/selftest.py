#!/usr/bin/env python3
"""Stage 5 self-test (`mil selftest`): the trusted shell against the frozen model, with mutants.

1. Build the CLI and the oracle. Copy the oracle binary aside: every later run uses this copy,
   built from the unmutated sources, as the reference.
2. Differential test: `<cli> {dir} serve` against the oracle on random command sequences
   (`tools/difftest.py`, the app's generator). It must agree on every answer, also after `serve` is
   stopped and after it is killed (twice in each sequence): answered commands are on disk. The app's own CLI
   test (`--test`, for the one-shot path `serve` does not reach) must pass too.
3. Mutation testing. `mil` chooses the mutants, not the app: fixed operators applied to the
   shell's source files (string and number literals, comparisons, boolean operators), at sites
   outside comments, evenly sampled up to a maximum. Each mutant that builds is run through the
   differential test, then the app's CLI test; it is killed if either fails. Because the oracle binary was copied before
   any mutation, a mutant in a parser or printer shared with the oracle is still caught.
   The score is killed / built, and must reach the minimum.
   The generator, the shell and the app's tests are the app's own code, so none of them runs where
   it could touch the verdict: the generator is a separate process that only returns lines, and
   the shell and the tests run in `bwrap` with the sources (and the backups of the mutated files)
   hidden. Every binary a test sees, mutated or not, ends in fresh random bytes, so a test cannot
   recognize a mutant by the file's hash. The report says which mutants only the app's tests killed.
4. Restore every file (also on an interrupt), rebuild the CLI, write `.mil/selftest.json`.

    python3 -I tools/selftest.py --impl <impl dir> --cli <target>:<binary> --oracle <target>:<binary>
        --gen tests/gen_commands.py --file <shell source>… [--test tests/cli_test.sh]
        [--runs N] [--length N] [--min-score F] [--max-mutants N]

Exit 0 when the differential test passes and the score reaches the minimum; 1 otherwise; 2 on
usage errors.
"""
import argparse, json, os, re, shlex, shutil, signal, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
DIFFTEST = os.path.join(HERE, "difftest.py")

# (name, regex, replacement function). Each match is one mutation site.
OPERATORS = [
    ("string", re.compile(r'"((?:[^"\\\n]|\\.)*)"'),
     lambda m: '"~' + m.group(1) + '"'),  # at the front: breaks whole-line and prefix checks alike
    ("eq", re.compile(r"(?<![=!<>])==(?!=)"), lambda m: "!="),
    ("neq", re.compile(r"!="), lambda m: "=="),
    ("and", re.compile(r"&&"), lambda m: "||"),
    ("or", re.compile(r"\|\|"), lambda m: "&&"),
    ("le", re.compile(r"(?<=\s)(<=|≤)(?=\s)"), lambda m: "<"),
    ("lt", re.compile(r"(?<=\s)<(?=\s)"), lambda m: "≤"),
    ("ge", re.compile(r"(?<=\s)(>=|≥)(?=\s)"), lambda m: ">"),
    ("gt", re.compile(r"(?<=\s)>(?=\s)"), lambda m: "≥"),
    ("bool", re.compile(r"\b(true|false)\b"), lambda m: "false" if m.group(1) == "true" else "true"),
    ("num", re.compile(r"(?<![\w.'])(\d+)(?![\w.])"), lambda m: str(int(m.group(1)) + 1)),
]


CHAR = re.compile(r"""'(?:[^\\'\n]|\\(?:x[0-9a-fA-F]{2}|u[0-9a-fA-F]{4}|[^\n]))'""")


def read(path):
    """A source as it is: with its own line ends."""
    with open(path, encoding="utf-8", newline="") as f: return f.read()


def write(path, text):
    with open(path, "w", encoding="utf-8", newline="") as f: f.write(text)


RAW = re.compile(r'r(#*)"')


def code_mask(src):
    """For each character, True if it is code: not in a comment and not on an import/open line."""
    return scan(src)[0]


def without_comments(src):
    """The source with a space for every character this script takes for a comment. Which strings hold code in
    braces (`throwError "{x}"`) only Lean knows, and a wrong guess can take code for a comment, which would
    then get no mutants. So `main` compiles this too: the program must come out the same."""
    comment = scan(src)[1]
    return "".join(" " if k and c not in "\r\n" else c for c, k in zip(src, comment))


def scan(src):
    mask, comment = [True] * len(src), [False] * len(src)
    i, n = 0, len(src)
    stack = []  # open strings that take code in braces: the depth of braces inside, or None in their text
    in_str = False
    while i < n:
        c = src[i]
        if in_str or (stack and stack[-1] is None):
            if c == "\\": i += 2; continue
            if c == '"':
                if in_str: in_str = False
                else: stack.pop()
            elif c == "{" and not in_str: stack[-1] = 0
            i += 1; continue
        raw = RAW.match(src, i)
        if raw and not (i and (src[i - 1].isalnum() or src[i - 1] in "_'!")):
            j = src.find('"' + raw.group(1), raw.end())
            i = n if j < 0 else j + 1 + len(raw.group(1)); continue
        if c == '"':
            if i and src[i - 1] == "!": stack.append(None)
            else: in_str = True
            i += 1; continue
        if stack and c == "{": stack[-1] += 1
        if stack and c == "}": stack[-1] = stack[-1] - 1 if stack[-1] else None; i += 1; continue
        char = CHAR.match(src, i)  # '"' opens no string (and the ' of a name such as x' no character)
        if char and not (i and (src[i - 1].isalnum() or src[i - 1] in "_'")): i = char.end(); continue
        if src.startswith("--", i):
            j = src.find("\n", i); j = n if j < 0 else j
            for k in range(i, j): mask[k], comment[k] = False, True
            i = j; continue
        if src.startswith("/-", i):  # block, doc and module comments (nested)
            depth, j = 0, i
            while j < n:
                if src.startswith("/-", j): depth += 1; j += 2; continue
                if src.startswith("-/", j):
                    depth -= 1; j += 2
                    if depth == 0: break
                    continue
                j += 1
            for k in range(i, j): mask[k], comment[k] = False, True
            i = j; continue
        i += 1
    pos = 0
    for line in src.split("\n"):
        if re.fullmatch(r"\s*(import|open|namespace|end|set_option)\b[\w\s.'«»()]*", line) and not re.search(r"\bin\s+\S|\bdef\b", line):
            for k in range(pos, pos + len(line)): mask[k] = False
        pos += len(line) + 1
    return mask, comment


def sites(path):
    """Every (file, start, end, operator, original, replacement, line) mutation site in a file."""
    src = read(path)
    mask = code_mask(src)
    out = []
    for name, rx, rep in OPERATORS:
        for m in rx.finditer(src):
            if not mask[m.start()]: continue
            new = rep(m)
            if new == m.group(0): continue
            out.append((path, m.start(), m.end(), name, m.group(0), new, src.count("\n", 0, m.start()) + 1))
    out.sort(key=lambda s: (s[0], s[1], s[3]))
    return out


def sample(all_sites, k, per_file=3):
    """At most `k` sites, evenly spread, then more where a file has fewer than `per_file` (or all it has)."""
    if len(all_sites) <= k: return all_sites
    chosen = {(i * len(all_sites)) // k for i in range(k)}
    for f in {s[0] for s in all_sites}:
        mine = [i for i, s in enumerate(all_sites) if s[0] == f]
        lacking = min(per_file, len(mine)) - len(chosen.intersection(mine))
        chosen.update([i for i in mine if i not in chosen][:max(0, lacking)])
    return [all_sites[i] for i in sorted(chosen)]


BUILD = ["lake", "build"]  # `mil` passes its sandboxed command (--build)


def lake_build(impl, target):
    p = subprocess.run(BUILD + [target], cwd=impl, capture_output=True, text=True)
    return p.returncode == 0, p.stdout + p.stderr


def executable(impl, spec):
    """`<lean_exe target>:<binary name>` (mil reads them from the checked lakefile), as the target and
    the path of the binary it builds."""
    target, name = spec.split(":")
    return target + ":exe", os.path.join(impl, ".lake", "build", "bin", name)  # the executable, not a library of that name


BWRAP = ["bwrap", "--ro-bind", "/", "/", "--tmpfs", "/run", "--dev", "/dev", "--proc", "/proc", "--unshare-all",
         "--die-with-parent", "--new-session"]  # as in difftest.py


def run_app_test(impl, test, cli, oracle, tmp):
    """Run one of the app's own tests. It sees `tests/` and the two binaries at their usual paths,
    and nothing else of the implementation: no sources, no backups, no build traces."""
    stage = tempfile.mkdtemp(dir=tmp)
    bins, work = os.path.join(stage, "bin"), os.path.join(stage, "tmp")
    os.mkdir(bins); os.mkdir(work)
    for src, name in ((cli, os.path.basename(cli)), oracle):
        dst = os.path.join(bins, name)
        shutil.copy2(src, dst)
        with open(dst, "ab") as f: f.write(os.urandom(16 + os.urandom(1)[0]))  # an ELF file ignores a tail
    private = ["--tmpfs", "/tmp"] if not (impl + "/").startswith("/tmp/") else []
    tests = os.path.join(impl, "tests")
    argv = BWRAP + private + ["--tmpfs", tmp, "--tmpfs", impl, "--ro-bind", tests, tests,
        "--ro-bind", bins, os.path.dirname(cli), "--bind", work, work, "--setenv", "TMPDIR", work,
        "--chdir", impl, os.path.join(impl, test)]
    env = {k: v for k, v in os.environ.items() if k != "MIL_ORACLE_COVERAGE"}
    try:
        p = subprocess.run(argv, capture_output=True, text=True, timeout=600, env=env)
        return p.returncode == 0, (p.stdout + p.stderr).strip()
    except subprocess.TimeoutExpired:
        return False, f"{test}: timed out"
    finally:
        shutil.rmtree(stage, ignore_errors=True)


RESTARTS = 2  # per command sequence: one at the end of input, one by SIGKILL


class ToolFailure(Exception):
    """The differential test itself failed (its generator, its sandbox), not the shell."""


def difftest(sut, oracle, gen, runs, length, timeout, shrink, coverage=None, sandbox=()):
    args = [sys.executable, "-I", DIFFTEST, "--sut", sut, "--oracle", shlex.quote(oracle), "--gen", gen,
            "--runs", str(runs), "--length", str(length), "--timeout", str(timeout), "--restarts", str(RESTARTS), *sandbox]
    if not shrink: args.append("--no-shrink")
    env = dict(os.environ)
    env.pop("MIL_ORACLE_COVERAGE", None)
    if coverage: env["MIL_ORACLE_COVERAGE"] = coverage
    p = subprocess.run(args, capture_output=True, text=True, env=env)
    out = (p.stdout + p.stderr).strip()
    # a test that broke says nothing about the shell: it must not count as a mutant caught
    if p.returncode != 0 and "difftest: DISAGREEMENT" not in p.stdout: raise ToolFailure(out)
    return p.returncode == 0, out


def read_coverage(path):
    """Constructor hit counts from the generated oracle's coverage file: one line per command,
    `<command constructor index> <answer constructor index>`, or `usage` for a line that did not parse."""
    cmds, answers, usage = {}, {}, 0
    if os.path.exists(path):
        for line in open(path):
            w = line.split()
            if w == ["usage"]: usage += 1
            elif len(w) == 2 and all(x.isdigit() for x in w):
                cmds[w[0]] = cmds.get(w[0], 0) + 1
                answers[w[1]] = answers.get(w[1], 0) + 1
    return {"commands": cmds, "answers": answers, "usage": usage}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--impl", required=True)
    ap.add_argument("--cli", required=True, help="the CLI executable (serves `<dir> serve`), as <lean_exe target>:<binary name>")
    ap.add_argument("--oracle", required=True, help="the model oracle executable, likewise")
    ap.add_argument("--gen", required=True, help="generator, relative to --impl")
    ap.add_argument("--file", action="append", required=True, help="shell source to mutate, relative to --impl")
    ap.add_argument("--runs", type=int, default=20)
    ap.add_argument("--length", type=int, default=200)
    ap.add_argument("--min-score", type=float, default=0.7)
    ap.add_argument("--max-mutants", type=int, default=30)
    ap.add_argument("--timeout", type=int, default=30, help="seconds per sequence (a hung mutant is killed)")
    ap.add_argument("--coverage", action="store_true",
                    help="the oracle is mil's generated one: record which command and answer constructors the generator reached")
    ap.add_argument("--test", action="append", default=[],
                    help="the app's own test of the CLI, relative to --impl (e.g. tests/cli_test.sh); a mutant it fails is killed")
    ap.add_argument("--build", help="JSON list: the command that builds a target of the implementation (mil's, in its sandbox)")
    a = ap.parse_args()
    global BUILD
    if a.build: BUILD = json.loads(a.build)
    impl = os.path.realpath(a.impl)
    cli_target, cli = executable(impl, a.cli)
    oracle_target, oracle_bin = executable(impl, a.oracle)
    files = [os.path.join(impl, f) for f in a.file]
    gen = os.path.join(impl, a.gen)
    for f in files + [gen]:
        if not os.path.isfile(f): print(f"selftest: {f} not found"); sys.exit(2)
    originals = {f: read(f) for f in files}
    stale = [f for f in files if os.path.exists(f + ".mil-orig")]
    if stale:
        print(f"selftest: an earlier run was interrupted; restore from {stale[0]}.mil-orig first"); sys.exit(2)
    for f in files: shutil.copyfile(f, f + ".mil-orig")

    def restore(*_):
        for f, s in originals.items():
            write(f, s)
            if os.path.exists(f + ".mil-orig"): os.remove(f + ".mil-orig")
    signal.signal(signal.SIGTERM, lambda *_: (restore(), sys.exit(1)))

    report = {"runs": a.runs, "length": a.length, "min_score": a.min_score, "files": a.file}
    ok = False
    tmp = tempfile.mkdtemp(prefix="mil-selftest-")
    try:
        for t in (cli_target, oracle_target):
            built, log = lake_build(impl, t)
            if not built: print(f"selftest: `lake build {t}` failed:\n{log[-2000:]}"); sys.exit(1)
        # (lines in any order: the compiler may release two variables in either. Code that was left out has fewer)
        compiled = lambda: [sorted(read(os.path.join(impl, ".lake", "build", "ir", os.path.splitext(f)[0] + ".c")).split("\n"))
                            for f in a.file]
        before = compiled()
        for f, s in originals.items(): write(f, without_comments(s))
        same, log = lake_build(impl, cli_target)
        same = same and compiled() == before
        for f, s in originals.items(): write(f, s)
        if not same or not lake_build(impl, cli_target)[0]:
            print("selftest: FAILED: without what look like comments, the shell compiles to another program (or not at all). "
                  f"Avoid comment marks inside strings, and #guard_msgs, in {', '.join(a.file)}"); return
        oracle = os.path.join(tmp, "oracle")
        shutil.copy2(oracle_bin, oracle)
        sut = f"{shlex.quote(cli)} {{dir}} serve"
        cov = os.path.join(tmp, "coverage") if a.coverage else None
        # the shell sees its own binary and its state: not the oracle, not the sources
        box = ["--sandbox", "--hide", impl, "--hide", tmp, "--show", cli]
        agree, out = difftest(sut, oracle, gen, a.runs, a.length, a.timeout, True, cov, box)
        report["difftest"] = {"passed": agree, "output": out.splitlines()[-12:]}
        if cov:
            report["coverage"] = read_coverage(cov)
            c = report["coverage"]
            print(f"selftest: coverage: {len(c['commands'])} command and {len(c['answers'])} answer constructors reached, {c['usage']} unparsable lines")
        print(out.splitlines()[-1] if agree else out)
        if not agree:
            print("selftest: FAILED (the shell disagrees with the model)"); return
        def tests_pass():
            for t in a.test:
                ok, out = run_app_test(impl, t, cli, (oracle, os.path.basename(oracle_bin)), tmp)
                if not ok: return False, out
            return True, ""
        good, out = tests_pass()
        report["tests"] = {"commands": a.test, "passed": good}
        if not good:
            print(f"selftest: FAILED (the app's own test fails on the unmutated shell):\n{out[-1500:]}"); return
        chosen = sample([s for f in files for s in sites(f)], a.max_mutants)
        built_n, killed, survived, unbuilt, by_tests = 0, 0, [], 0, []
        for (f, st, en, op, old, new, line) in chosen:
            src = originals[f]
            write(f, src[:st] + new + src[en:])
            try:
                b, _ = lake_build(impl, cli_target)
                if not b: unbuilt += 1; continue
                built_n += 1
                # a short run kills most mutants; only one that survives it gets the full run
                agree, _ = difftest(sut, oracle, gen, max(3, a.runs // 4), a.length, a.timeout, False, None, box)
                if agree: agree, _ = difftest(sut, oracle, gen, a.runs, a.length, a.timeout, False, None, box)
                only_tests = agree
                if agree: agree, _ = tests_pass()
                rel = os.path.relpath(f, impl)
                if agree: survived.append({"file": rel, "line": line, "operator": op, "from": old, "to": new})
                else:
                    killed += 1
                    if only_tests: by_tests.append(f"{rel}:{line}")
            finally:
                write(f, src)
        score = killed / built_n if built_n else 0.0
        report["mutants"] = {"sites_sampled": len(chosen), "built": built_n, "did_not_build": unbuilt,
                             "killed": killed, "score": round(score, 3), "survived": survived,
                             "killed_only_by_app_tests": by_tests}
        print(f"selftest: {len(chosen)} mutants, {built_n} built, {killed} killed, score {score:.2f} (minimum {a.min_score})")
        print(f"selftest: {killed - len(by_tests)} killed by the comparison with the model, {len(by_tests)} only by the app's own tests")
        for s in survived:
            print(f"  survived: {s['file']}:{s['line']} {s['operator']} {s['from']} -> {s['to']}")
        ok = built_n > 0 and score >= a.min_score
        if built_n == 0: print("selftest: FAILED (no mutant built: nothing shows the test can fail)")
        elif not ok: print("selftest: FAILED (mutation score below the minimum: the tests miss changes to the shell)")
    except KeyboardInterrupt:
        print("selftest: interrupted")
    except ToolFailure as e:
        print(f"selftest: FAILED (the differential test could not run):\n{str(e)[-1500:]}")
    finally:
        restore()
        shutil.rmtree(tmp, ignore_errors=True)
        rebuilt, _ = lake_build(impl, cli_target)  # the binary matches the restored source again
        report["passed"] = ok and rebuilt
        os.makedirs(os.path.join(impl, ".mil"), exist_ok=True)
        with open(os.path.join(impl, ".mil", "selftest.json"), "w") as fh:
            json.dump(report, fh, indent=2)
    if report["passed"]: print("selftest: PASSED")
    return report["passed"]


if __name__ == "__main__":
    # every early return (a failed build, a disagreement, a failing test) returns None: a failure
    sys.exit(0 if main() is True else 1)
