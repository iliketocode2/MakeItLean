#!/usr/bin/env python3
"""Write the parts of `plugin/` that have their source elsewhere in the repository.

An installed plug-in is a copy of `plugin/` alone, so it cannot reach `tools/hooks/` or `.claude/agents/`:

- plugin/hooks/*.py   the guards, copied from tools/hooks/
- plugin/agents/*.md  the roles of .claude/agents/, with a preamble that says where things are in the user's project

    python3 -I tools/build_plugin.py            write them
    python3 -I tools/build_plugin.py --check    exit 1 if they are not up to date (part of tests/all.sh)
"""
import os, sys

ROOT = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
GUARDS = ["guard_locked.py", "guard_role.py", "shellwrites.py"]
OWN = ["guard_sign.py", "after_plan.py"]  # plugin/hooks/ files that are written there
PREAMBLE = """# Where things are

You work from the main folder of the user's project, which is not a MakeItLean checkout. You are given one **part** of it
to work on, in `rules/<part>/`. The framework's instructions are written for apps inside the checkout. Read them this way:

- Run `mil-home`: it prints the folder of the MakeItLean checkout. `agents/`, `knowledge/`, `docs/`, `templates/`, `tools/`,
  `lean/`, `cli/` and the worked examples (`examples/feed/`, `examples/counter/`, `examples/ledger/`, `examples/kvstore/`)
  are in it, so the file to read first is `<that folder>/agents/AGENTS.md`. All of it is read-only to you.
- `examples/<app>/` means your part, `rules/<part>/`. What the part must do is in `rules/PICKS.md`, under its name.
- `mil` is on your PATH. Run it from the project's main folder, for example `mil check rules/<part>/mil.json`.
- The rest of the project, including other parts and `rules/PICKS.md`, is not yours to change, and a hook blocks it.
- If `mil-home` or `mil` prints an error, stop and report it. Do not install anything.

# One review, at the end

The user reviews everything once, when the whole project is built. Where the instructions tell you to ask, to wait for an
approval or a sign-off, or to run `mil freeze`, do this instead:

- **Do not ask and do not wait.** Take the safer answer: the one that shows less, allows less or changes less. Report it, so
  that it gets into the part's `REQUIREMENTS.md` under "Assumptions", where the user will see it.
- **The rule stays an unsigned draft.** Everything works on a draft: `mil check`, `mil build`, `mil judge`, and for the audit
  `mil audit --allow-unfrozen rules/<part>/mil.json`.
- **Never run `mil freeze`.** Only the user signs, and a hook blocks it. Never call the part approved or ready to release.
- A part that already has a `spec.lock` is signed. If its rule has to change, stop and report it.
- `REQUIREMENTS.md` has a fixed form, because the page for the user is made from it. `mil-review --form` prints it.

"""


def read(*path):
    with open(os.path.join(ROOT, *path), encoding="utf-8") as f:
        return f.read()


def generated():
    out = {("plugin", "hooks", n): read("tools", "hooks", n) for n in GUARDS}
    for n in sorted(os.listdir(os.path.join(ROOT, ".claude", "agents"))):
        if n.startswith("mil-") and n.endswith(".md"):
            front, body = read(".claude", "agents", n).split("\n---\n", 1)
            out["plugin", "agents", n] = front + "\n---\n\n" + PREAMBLE + "# Your role\n\n" + body.lstrip("\n")
    return out


def main():
    want, check = generated(), "--check" in sys.argv[1:]
    have = {("plugin", d, n) for d in ("hooks", "agents") for n in os.listdir(os.path.join(ROOT, "plugin", d))
            if n.endswith((".py", ".md")) and n not in OWN}
    stale = sorted([p for p in want if p not in have or read(*p) != want[p]] + list(have - set(want)))
    if check:
        for p in stale:
            print(f"build_plugin: {'/'.join(p)} is not up to date: run python3 -I tools/build_plugin.py")
        sys.exit(1 if stale else 0)
    for p in stale:
        path = os.path.join(ROOT, *p)
        if p in want:
            with open(path, "w", encoding="utf-8") as f:
                f.write(want[p])
        else:
            os.remove(path)
        print(f"{'wrote' if p in want else 'removed'} {'/'.join(p)}")


if __name__ == "__main__":
    main()
