#!/usr/bin/env python3
"""Differential test: a system under test against the Lean reference-model oracle.

Both sides speak the app's line protocol: one command per stdin line, one answer per stdout line.
The driver generates random command sequences, runs each through both, and requires identical
answers. A mismatch is shrunk to a short failing sequence and printed.

    python3 tools/difftest.py --sut 'examples/counter/impl/.lake/build/bin/counter {dir} serve' \\
        --oracle examples/counter/impl/.lake/build/bin/counter-oracle \\
        --gen examples/counter/impl/tests/gen_commands.py --runs 50 --length 200

  --sut     command for the system under test; `{dir}` is replaced by a fresh empty directory per
            run (the system's state lives there). For a non-Lean shell, point this at an adapter
            that speaks the line protocol and talks to the shell (for example over HTTP).
  --oracle  command for the oracle (`<app>-oracle`: the frozen spec's model, from the empty state).
  --gen     a Python file defining `gen(rng, n) -> list[str]`: n protocol lines, drawn with `rng`
            (a `random.Random`). It should reach every command, every error and every limit.
            It runs in a process of its own (in a sandbox where `bwrap` works) and only its lines
            come back: it is the app's code, and must not be able to touch the comparison.
  --sandbox `mil selftest` passes this: refuse to run without `bwrap`, and run the system in it
            too, with a read-only file system except its state. `--hide DIR` empties a directory
            there and `--show FILE` puts one file back.

Exit 0 when every run agrees; 1 on the first disagreement (after shrinking); 2 on usage errors.
"""
import argparse, json, os, shlex, shutil, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor


TIMEOUT = 600


# a read-only view of the machine: no network, no other processes, killed with its parent. `/run` is
# covered: its sockets (docker, WSL's way to start Windows programs) work through a read-only bind
BWRAP = ["bwrap", "--ro-bind", "/", "/", "--tmpfs", "/run", "--dev", "/dev", "--proc", "/proc", "--unshare-all",
         "--die-with-parent", "--new-session"]
SUT_SANDBOX = None  # (hide, show) when the system runs in the sandbox

# runs in the generator's process: source and settings on stdin, the sequences on stdout
GEN_RUNNER = """
import json, random, sys, types
q, out = json.load(sys.stdin), sys.stdout
sys.stdout = sys.stderr
m = types.ModuleType("difftest_gen"); m.__file__ = q["name"]; sys.modules["difftest_gen"] = m
exec(compile(q["src"], q["name"], "exec"), m.__dict__)
json.dump([list(m.gen(random.Random(q["seed"] * 1_000_003 + r), q["length"])) for r in range(q["runs"])], out)
"""


def have_bwrap():
    return shutil.which("bwrap") is not None and \
        subprocess.run(BWRAP + ["true"], capture_output=True).returncode == 0


def generate(path, seed, runs, length, sandboxed):
    """The generator's command sequences, checked to be plain protocol lines."""
    argv = [sys.executable, "-I", "-c", GEN_RUNNER]
    if sandboxed: argv = BWRAP + ["--tmpfs", "/tmp", "--clearenv", "--chdir", "/"] + argv
    q = {"src": open(path, encoding="utf-8").read(), "name": path, "seed": seed, "runs": runs, "length": length}
    try:
        p = subprocess.run(argv, input=json.dumps(q), capture_output=True, text=True, timeout=TIMEOUT)
        seqs = json.loads(p.stdout) if p.returncode == 0 else None
    except (subprocess.TimeoutExpired, ValueError):
        p, seqs = None, None
    if seqs is None:
        print(f"difftest: the generator {path} failed: {p.stderr.strip()[-800:] if p else 'timeout or bad output'}"); sys.exit(2)
    ok = isinstance(seqs, list) and len(seqs) == runs and all(
        isinstance(s, list) and s and all(isinstance(l, str) and "\n" not in l and "\r" not in l for l in s) for s in seqs)
    if not ok:
        print(f"difftest: {path}: gen(rng, n) must return a non-empty list of one-line strings"); sys.exit(2)
    return seqs


def run(cmd, lines, tmp_root, system=False):
    with tempfile.TemporaryDirectory(dir=tmp_root) as d:
        argv = [a.replace("{dir}", d + "/state") for a in shlex.split(cmd)]
        env = dict(os.environ)
        if not system and SUT_SANDBOX:  # the oracle is built with the app's code too
            cov = env.get("MIL_ORACLE_COVERAGE")
            if cov: open(cov, "a").close()
            argv = BWRAP + (["--bind", cov, cov] if cov else []) + ["--chdir", "/"] + argv
        if system:
            env.pop("MIL_ORACLE_COVERAGE", None)  # the oracle's to write, not the system's
            if SUT_SANDBOX:
                hide, show = SUT_SANDBOX
                argv = BWRAP + [x for h in hide for x in ("--tmpfs", h)] + \
                    [x for f in show for x in ("--ro-bind", f, f)] + ["--bind", d, d, "--chdir", d] + argv
        try:
            p = subprocess.run(argv, input="".join(l + "\n" for l in lines), capture_output=True, text=True, timeout=TIMEOUT, env=env)
        except subprocess.TimeoutExpired:
            return [], -1, f"timed out after {TIMEOUT} s"
        return p.stdout.splitlines(), p.returncode, p.stderr


def disagree(sut, oracle, lines, tmp_root):
    """None if both sides agree on `lines`, else a description of the first difference."""
    a, rc_a, err_a = run(sut, lines, tmp_root, system=True)
    b, _, _ = run(oracle, lines, tmp_root)
    for i, line in enumerate(lines):
        x = a[i] if i < len(a) else f"<no answer; exit {rc_a}; stderr: {err_a.strip()[:200]}>"
        y = b[i] if i < len(b) else "<no answer>"
        if x != y:
            return i, x, y
    if len(a) != len(b):
        return len(lines), f"{len(a)} answer lines", f"{len(b)} answer lines"
    return None


def shrink(sut, oracle, lines, tmp_root):
    """A shorter sequence that still disagrees: cut after the first difference, then drop lines."""
    i, _, _ = disagree(sut, oracle, lines, tmp_root)
    lines = lines[: i + 1]
    k = 0
    while k < len(lines) - 1:
        trial = lines[:k] + lines[k + 1:]
        if disagree(sut, oracle, trial, tmp_root):
            lines = trial
        else:
            k += 1
    return lines


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--sut", required=True)
    ap.add_argument("--oracle", required=True)
    ap.add_argument("--gen", required=True)
    ap.add_argument("--runs", type=int, default=50)
    ap.add_argument("--length", type=int, default=200)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--timeout", type=int, default=600, help="seconds per sequence and side")
    ap.add_argument("--no-shrink", action="store_true", help="report the first disagreement unshrunk")
    ap.add_argument("--sandbox", action="store_true", help="require bwrap, and run the system in it too")
    ap.add_argument("--hide", action="append", default=[], help="with --sandbox: a directory the system sees empty")
    ap.add_argument("--show", action="append", default=[], help="with --sandbox: a file put back under a hidden directory")
    args = ap.parse_args()
    global TIMEOUT, SUT_SANDBOX
    TIMEOUT = args.timeout
    if not os.path.isfile(args.gen):
        print(f"cannot load generator {args.gen}"); sys.exit(2)
    sandboxed = have_bwrap()
    if args.sandbox:
        if not sandboxed:
            print("difftest: --sandbox needs a working `bwrap` (run `mil doctor`)"); sys.exit(2)
        SUT_SANDBOX = (args.hide, args.show)
    sequences = generate(args.gen, args.seed, args.runs, args.length, sandboxed)
    with tempfile.TemporaryDirectory() as tmp_root:
        total = 0
        # side by side (most of a run is waiting for fsync), except when the oracle records coverage:
        # its processes would write to one file at once
        workers = 1 if os.environ.get("MIL_ORACLE_COVERAGE") else min(4, os.cpu_count() or 1)
        with ThreadPoolExecutor(workers) as pool:
            verdicts = []
            for k in range(0, len(sequences), workers):
                verdicts += pool.map(lambda l: disagree(args.sut, args.oracle, l, tmp_root), sequences[k:k + workers])
                if any(verdicts): break
        for r, (lines, differs) in enumerate(zip(sequences, verdicts)):
            total += len(lines)
            if differs:
                small = lines if args.no_shrink else shrink(args.sut, args.oracle, lines, tmp_root)
                i, got, want = disagree(args.sut, args.oracle, small, tmp_root)
                print(f"difftest: DISAGREEMENT in run {r} (seed {args.seed}), shrunk to {len(small)} commands:")
                for j, l in enumerate(small):
                    print(f"  {'>>' if j == i else '  '} {l}")
                print(f"  system answered: {got}\n  oracle answered: {want}")
                sys.exit(1)
        print(f"difftest: {args.runs} runs, {total} commands, system and oracle agree on every answer")


if __name__ == "__main__":
    main()
