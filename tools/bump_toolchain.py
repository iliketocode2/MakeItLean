#!/usr/bin/env python3
"""Move the framework to a new Lean version (the toolchain bump procedure, docs/GUIDE.md).

    python3 -I tools/bump_toolchain.py v4.37.1                       # dry run: what would change
    python3 -I tools/bump_toolchain.py v4.37.1 --apply               # every lean-toolchain not frozen
    python3 -I tools/bump_toolchain.py v4.37.1 --apply --frozen-too  # also frozen apps' (new sign-off)

Every tracked `lean-toolchain` names the same version. A file listed in an app's `spec.lock` is part
of a signed-off spec: it changes only with `--frozen-too`, and then that app's `spec.lock` is kept as
`spec.lock.v<N>` and the app needs the user's new sign-off and a new freeze, as for any spec change.
Without `--frozen-too` those apps stay on the old version, so the checkout is mixed: they still build
(each build uses its root package's toolchain) but rebuild the shared packages when you switch.

After `--apply`: `tests/all.sh`. Fix what the new Lean breaks; the frozen specs themselves can
only change through a new spec version. Then update the version named in CLAUDE.md, README.md and
agents/AGENTS.md (the dry run lists every file that names the old version).

Exit 0 on success, 1 if something stops the bump, 2 on usage errors.
"""
import argparse, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PREFIX = "leanprover/lean4:"


def git(*args):
    return subprocess.run(["git", "-C", ROOT, *args], capture_output=True, text=True, check=True).stdout


def frozen_files():
    """{tracked lean-toolchain path: the spec.lock that covers it}."""
    out = {}
    # from disk, not from git: a lock written during a bump (a re-freeze) is not tracked yet
    locks = []
    for d, dirs, fs in os.walk(ROOT):
        dirs[:] = [x for x in dirs if not x.startswith(".")]
        if "spec.lock" in fs: locks.append(os.path.relpath(os.path.join(d, "spec.lock"), ROOT))
    for lock in sorted(locks):
        app = os.path.dirname(lock)
        for line in open(os.path.join(ROOT, lock)):
            parts = line.split()
            if len(parts) == 2 and os.path.basename(parts[1]) == "lean-toolchain":
                out[os.path.normpath(os.path.join(app, parts[1]))] = lock
    return out


def tag_exists(tag):
    """True or False if the Lean repository answers; None when offline."""
    try:
        p = subprocess.run(["git", "ls-remote", "--tags", "https://github.com/leanprover/lean4", tag],
                           capture_output=True, text=True, timeout=30)
    except (subprocess.TimeoutExpired, OSError):
        return None
    if p.returncode != 0: return None
    return bool(p.stdout.strip())


def next_lock_name(lock):
    k = 1
    while os.path.exists(os.path.join(ROOT, f"{lock}.v{k}")): k += 1
    return f"{lock}.v{k}"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("version", help="a Lean release tag, e.g. v4.37.1")
    ap.add_argument("--apply", action="store_true", help="write the files (default: dry run)")
    ap.add_argument("--frozen-too", action="store_true",
                    help="also frozen apps' lean-toolchain; keeps their spec.lock as spec.lock.v<N> (needs a new sign-off)")
    a = ap.parse_args()
    if not re.fullmatch(r"v4\.\d+\.\d+(-rc\d+)?", a.version):
        print(f"bump: {a.version}: expected a Lean release tag such as v4.37.1"); sys.exit(2)
    if "-rc" in a.version:
        print(f"bump: {a.version} is a release candidate; the framework pins stable releases"); sys.exit(1)
    exists = tag_exists(a.version)
    if exists is False:
        print(f"bump: {a.version} is not a tag of leanprover/lean4"); sys.exit(1)
    if exists is None:
        print(f"bump: WARNING: could not reach github.com to check that {a.version} exists")

    want = f"{PREFIX}{a.version}\n"
    files = git("ls-files", "*lean-toolchain").split()
    current = {f: open(os.path.join(ROOT, f)).read() for f in files}
    olds = sorted({c.strip() for c in current.values()})
    frozen = frozen_files()
    change = [f for f in files if current[f] != want and (a.frozen_too or f not in frozen)]
    skipped = [f for f in files if current[f] != want and f in frozen and not a.frozen_too]
    locks = sorted({frozen[f] for f in change if f in frozen})

    print(f"bump: {', '.join(olds)} → {want.strip()}")
    for f in change: print(f"  change  {f}" + (f"  (frozen: {frozen[f]})" if f in frozen else ""))
    for f in skipped: print(f"  keep    {f}  (frozen by {frozen[f]}; --frozen-too moves it, with a new sign-off)")
    for lock in locks: print(f"  lock    {lock} → {next_lock_name(lock)} (the app needs the user's sign-off and a new freeze)")
    if not change:
        print("bump: nothing to change"); return 0
    mentions = set()
    for old in olds:
        ver = old.split(":")[-1]
        try: mentions |= set(git("grep", "-l", "-F", ver, "--", ":!*lean-toolchain").split())
        except subprocess.CalledProcessError: pass
    if mentions:
        print("  files that name the old version (update the current ones by hand; leave history as it was):")
        for m in sorted(mentions): print(f"    {m}")
    if not a.apply:
        print("Dry run: nothing changed. Rerun with --apply."); return 0
    for f in change:
        open(os.path.join(ROOT, f), "w").write(want)
    for lock in locks:
        os.rename(os.path.join(ROOT, lock), os.path.join(ROOT, next_lock_name(lock)))
    print(f"Applied. Next: tests/all.sh (elan fetches {a.version} on the first build).")
    if locks:
        print("Frozen apps moved: show each its review, get the user's sign-off, then freeze it again.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
