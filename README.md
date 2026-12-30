# MakeItLean

A framework in which AI coding agents build **the most efficient program that is still right**. The design is worked out
and proven in Lean 4 first. The fast code comes after, in C, C++ or Lean, and is checked against that design.

1. **You say what is right.** An agent turns your requirements into a plain Lean definition. A second agent tries to break
   it. You review it with an English line beside every definition, and sign it off.
2. **You say what is best.** A goal file names the measure, the workload and the limits, and is signed with the spec.
3. **The design is proven.** Agents look for work that can be skipped, and prove that skipping it changes no answer.
4. **The fast code is tested against the rule.** `mil` compares every C or C++ function with the Lean definition of the
   right answer, on thousands of random inputs, and plants bugs to see whether that comparison would notice them.
5. **Only real gains stay.** `mil improve` measures each idea against the best version so far. It keeps what is right and
   measurably better, and logs the rest so that nobody tries it again.

The example is a small web server, [examples/feed](examples/feed). A proven shortcut and a few measured changes took it
from about 60 to 3.6 microseconds of processor time per request, on one laptop, with clients that send 16 requests at a
time ([every idea, with its result](examples/feed/IMPROVEMENTS.md)).

**What this does not do.** Speed is measured, never proven, and holds for one machine and one workload. C and C++ parts
are tested, not proven. `TRUST.md` in each app says which part rests on what, and [GUARANTEES.md](docs/GUARANTEES.md) says
what the checks can miss: they stop an agent that cuts corners, not a determined attacker.

Status: research prototype, version 0.7.1 ([versions and compatibility](docs/COMPATIBILITY.md)).

| To | Read |
|---|---|
| make a program fast, step by step | [docs/OPTIMIZE.md](docs/OPTIMIZE.md) |
| install, choose a template, give the approvals only you can give | [docs/GUIDE.md](docs/GUIDE.md) |
| call a proven function from another program, and check it in CI | [docs/INTEGRATION.md](docs/INTEGRATION.md) |
| know what an audit shows and what it does not | [docs/GUARANTEES.md](docs/GUARANTEES.md) |
| see the design and its history | [docs/PLAN.md](docs/PLAN.md), [docs/PHASE6.md](docs/PHASE6.md) |

## Install

Linux or WSL natively (native Windows Lean is blocked by Smart App Control), or anywhere with
Docker through the container: `docker build -t makeitlean .`, then `tools/mil-docker <command>` in
your project ([guide](docs/GUIDE.md#1-install)).

```bash
# Lean (elan); each project pins v4.37.1 in lean-toolchain
curl -sSfL https://raw.githubusercontent.com/leanprover/elan/master/elan-init.sh | sh -s -- -y --default-toolchain none
# the comparator's sandbox; on Ubuntu 24.04 unprivileged user namespaces may need enabling:
#   sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0
sudo apt-get install -y bubblewrap python3 g++   # g++ for parts in C and C++

git clone https://github.com/iliketocode2/MakeItLean.git ~/MakeItLean
cd ~/MakeItLean/cli && lake build          # builds `mil`
export PATH="$HOME/MakeItLean/cli/.lake/build/bin:$PATH"
mil doctor                                 # checks everything above, prints the fix for what is missing
```

`mil` finds the framework from where it was built. Set `MIL_HOME` to use another checkout.

## Start an app

Anywhere outside the checkout (your own repository):

```bash
mil init --fast --agent claude MyProg myprog # a fast program: a plain rule, a proven design, C++, a goal
mil init --lib --agent claude MyLib mylib    # a library of related functions
mil init --pure --agent codex MyFn myfn     # one pure function
mil init --agent claude MyApp myapp         # a command-line app on the LeanKV durable store
```

- **The framework comes by git.** The app's lakefiles require the framework by git URL, pinned to
  the checkout's current commit, so builds are reproducible. Commit and push the framework first,
  or `lake update` cannot fetch that commit. `MIL_GIT_URL` and `MIL_GIT_REV` override the source.
- **`--agent claude`** writes:
  - `CLAUDE.md`;
  - the role agents (`.claude/agents/mil-*.md`);
  - `.claude/settings.json`, whose guard hooks enforce frozen files and role areas.

  Start Claude Code in the app directory.
- **`--agent codex`** writes `AGENTS.md`. Codex has no hooks, so the only enforcement is
  `mil check-lock` and `mil audit`.

Then follow the stages in [agents/AGENTS.md](agents/AGENTS.md):

| Stage | What happens | Command |
|---|---|---|
| 0 | Requirements (`REQUIREMENTS.md`) | the user approves them |
| 1–2 | The spec, critic, review and sign-off | `mil review`, then `mil freeze mil.json <who>` |
| 3–4 | Implementation and proofs | `mil check mil.json` (fast loop), `mil judge mil.json` |
| 5–6 | Shell, tests, self-test, audit and `TRUST.md` | `mil selftest mil.json`, then `mil audit mil.json` |
| 7 | Make it fast | `mil native mil.json`, `mil improve mil.json "<idea>"` |

## Commands

```
mil init [--fast|--pure|--lib] [--agent claude|codex] <AppName> <dir>
mil check | review | contract | solution | judge [--paranoid] | check-lock | selftest | audit [--allow-unfrozen] <app>/mil.json
mil freeze <app>/mil.json <who>
mil upgrade [--apply] <app>/mil.json        move an app to this framework version
mil native | bench <app>/mil.json           test the C and C++ parts; compare speed with the best version
mil improve <app>/mil.json "<idea>"         test, measure, keep or reject, and log a change (--correct: a repair)
mil doctor | --version
mil --short | --verbose <command> …         on a terminal, `mil` shows the steps, the graphics and the verdict, and
                                            saves the full output in .lake/mil/. A script gets the full output
mil comparator [--paranoid] <impl_dir> <config.json>
```

`mil judge` runs `lake comparator` in a **staged judge workspace**: a temporary copy of only the
app's packages, deleted afterwards (`MIL_KEEP_JUDGE=1` keeps it).

## Layout

| Path | What |
|---|---|
| `lean/` | gates (English docs, holes, spec axioms, contract, verified-code audit) and the review generator |
| `cli/` | `mil`, in plain Lean with no dependencies |
| `templates/` | app templates: `fast/` (a fast program in C++ from a proven design), `lib/` (library), `pure/` (one function), `app/` (LeanKV substrate) |
| `agents/AGENTS.md`, `.claude/` | agent workflow, roles, guard hooks (`tools/hooks/`) |
| `examples/` | Feed (the fast web server), LeanKV (the durable substrate), Counter, Ledger (with a TypeScript HTTP shell) |
| `knowledge/` | Lean idioms (gathered on 4.36, checked on 4.37) and an index of reusable lemmas |
| `tests/all.sh` | every check (CI runs it, split into parts with `--part`); `tests/cheats/`: every known way to a false AUDIT PASSED, each rejected |
| `Dockerfile`, `tools/mil-docker` | the container |

## License

MIT, see [LICENSE](LICENSE).
