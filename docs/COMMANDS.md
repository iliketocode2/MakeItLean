# Commands

Everything that `mil` accepts, what it writes, and how to read what it prints. If a command fails, see
[TROUBLESHOOTING.md](TROUBLESHOOTING.md). For a first run, start with [START.md](START.md).

An **app** is a folder with a `mil.json`. Most commands take the path of that file, so inside the folder you write
`mil check mil.json`. Flags come before the path. `mil --help` lists the commands
that most people need. A command that `mil` does not know prints the usage line and ends with exit code 2.

A few words come back on this page:
- The **rule** is your definition of the right answer, in Lean. It is part of the **spec**, the files that you sign.
- The **design** is a faster way to the same answer, also in Lean, with a proof that it equals the rule.
- **Freezing** the spec means signing it: `mil` stores the hash of each file in `spec.lock`.

| You want to | Commands |
|---|---|
| [start](#start) | `mil doctor`, `mil init`, `mil --version` |
| [develop](#develop) | `mil check`, `mil judge`, `mil build`, `mil native`, `mil selftest`, `mil contract`, `mil solution`, `mil oracle` |
| [make it fast](#make-it-fast) | `mil improve`, `mil bench` |
| [sign](#sign) | `mil review`, `mil freeze`, `mil check-lock` |
| [audit before a release](#audit) | `mil audit`, `mil report` |
| [maintain](#maintain) | `mil upgrade`, `mil comparator` |

**About the times.** They come from one laptop and from small apps: the starter that `mil init --fast` creates, unless
another app is named. Yours will differ. The first command that builds a new app takes minutes longer, because it also
fetches and builds the framework.

## Start

### `mil doctor`
Checks whether this machine is ready: the framework checkout, Lean, the sandbox (`bubblewrap`), Python, git, and Node and
g++, which only some apps need. Each line starts with `PASS`, `WARN` or `FAIL`, and says how to fix what is missing. It
changes nothing. Run it first when something behaves oddly.

Exit code: 1 if any line says `FAIL`, else 0. Time: seconds.

### `mil init [--fast|--pure|--lib] [--agent claude|codex] <AppName> <dir>`
Creates an app in a new folder. The flags can come in any order, before the name.

| Flag | What you get |
|---|---|
| `--fast` | a small program that must be fast: a rule, a proven design, C++, a goal and a workload |
| `--pure` | one function |
| `--lib` | several related functions |
| none | a command-line program that keeps data on disk, on the LeanKV storage layer that comes with MakeItLean |
| `--agent claude` | also writes `CLAUDE.md` and `.claude/`: role instructions, and hooks that stop Claude Code from editing signed files |
| `--agent codex` | also writes `AGENTS.md`. Codex has no hooks, so only `mil check-lock` and `mil audit` notice a changed file |

The name has letters and digits only and starts with a letter. The folder must not exist yet. Create the app outside the
MakeItLean checkout: its build files then name the exact commit of the framework, which has to be one that
git can fetch. Such an app also gets `ci/mil-audit.yml`, a GitHub Actions workflow to copy
([INTEGRATION.md](INTEGRATION.md)). Inside the checkout, `--agent` writes nothing.

Exit code: 0, or 1 if the app could not be created. Time: under a second. Nothing is fetched yet.

### `mil --version`
Prints the version, the folder of the framework and its commit.

## Develop

### `mil check <app>/mil.json`
The command to run while you work. It checks that
- the spec is well formed and covers what you will sign;
- the checks in `<App>/SpecCritic/` pass;
- `TRUST.md` covers every requirement and cites proofs that exist;
- the design is proven to keep the contract that you sign, and the proof rests on nothing unproven;
- the goal, if there is one, can be used;
- the C and C++ parts, if there are any, match the rule (as `mil native` does).

**It is not a release check.** It does not compare the files with `spec.lock`, run the self-test, try the bridge, or run
and measure the finished program. `mil audit` does.

Writes: `impl/<App>Sol/Holes.lean`, build output in `.lake/`, and `native/mil_native.h`. Exit code: 0 if everything
passes, else 1. Time: about a minute for an app without C or C++, two to three minutes for the starter.

### `mil judge [--paranoid] <app>/mil.json`
Tries only the proof: does the design keep the contract, in most apps that it equals the rule? A contract that holds only
under a condition gets a line `NOTE: … is proven only where: …`. It builds the design in the sandbox and gives it to Lean's
comparator, an independent checker, on a temporary copy. `ACCEPTED` or `REJECTED` is the answer. `--paranoid` is the stricter mode that
`mil audit` uses.

Writes: `impl/<App>Sol/Holes.lean` and build output. Exit code: 0 for `ACCEPTED`, else 1. Time: about 20 seconds.

### `mil build <app>/mil.json [target…]`
Compiles the design in the sandbox: no network, and it can write only to `impl/.lake`. Use it instead of `lake build` in
`impl/`, which runs whatever the code does while it compiles, with your permissions. Targets are Lake's; without one, it
builds the default ones.

Exit code: 0 or 1. Time: seconds after the first build.

### `mil native <app>/mil.json`
Tests the C and C++ functions that `native/native.json` lists. For each one, `mil` asks Lean for the right answers to
thousands of random inputs and compares them, once as the code ships and once with memory checks. Then it plants bugs in
the code and counts how many of them that comparison notices. This is a test, not a proof.
[OPTIMIZE.md](OPTIMIZE.md) explains the fields of `native.json`.

A package without a `mil.json` can pass its `native/native.json` instead. The inputs are new on each run; the verdict
names the seed.

Writes: `native/mil_native.h`, the C prototypes, and `impl/<App>Sol/Holes.lean` if a function is compared with the design. Exit code: 0 or 1. Time: 70 to 90 seconds.

### `mil selftest <app>/mil.json`
For apps that keep data on disk. The command-line program around the proven code (the shell) is not proven. The self-test
sends it random commands, stops and kills it on the way, and compares every answer with the spec's own model. Then it
plants bugs in the shell and counts how many are caught. An app without a shell is skipped, with exit code 0.

Writes: `impl/.mil/selftest.json`. Exit code: 0 if the program agrees with the model and enough planted bugs are caught
(`min_score`, 0.7 unless `mil.json` says otherwise), else 1. Time: minutes, because each planted bug is a build.

### Smaller steps
`mil check` and `mil audit` run these where they are needed. Call them yourself to look at one thing.

| Command | What it does | Writes |
|---|---|---|
| `mil contract <app>/mil.json` | Are the functions that the spec leaves open, and what has to be proven about them, exactly those that `mil.json` lists? | nothing |
| `mil solution <app>/mil.json` | Fills in the open functions of the spec with your design, as `impl/fill.json` says | `impl/<App>Sol/Holes.lean` |
| `mil oracle <app>/mil.json` | Writes the program that answers by the spec's model, for the self-test. Only for apps that keep data on disk | `impl/<App>Impl/Oracle.lean` |

## Make it fast
Both commands need a `goal.json`, and a program in `native/` that `native/program.json` describes. Before they build
anything, they check `spec.lock` if there is one, because it holds the goal. Close other programs while they measure.

### `mil improve <app>/mil.json "<idea>"`
Change something in `native/`, then run this with a few words about the idea. It checks the proof, tests the C and C++,
compares the program's answers with the rule, and measures the old and the new version in turn on the same new inputs. If
the new one wins, it measures a second series, to rule out luck. The result goes into `IMPROVEMENTS.md`.

Writes: a row in `IMPROVEMENTS.md`, and the version in `.mil/versions/`. Exit code: 0 if this version is now the best one
(`start`, `kept` or `correction`), else 1, also when the idea was right and only brought no gain. Time: four to five minutes
when both series are measured.

### `mil improve --correct <app>/mil.json "<what was wrong>"`
For a repair. The version becomes the best one if it passes every test and stays within the limits, however fast it is.

### `mil improve --restore <app>/mil.json`
Puts the best version of the program back into `native/`. Your tests and notes there stay as they are. All of `native/` as
it was is saved in `.mil/before-restore/` first. Time: under a second.

### `mil bench <app>/mil.json [dir]`
Only measures: the program against the best version so far, or against the app folder `dir`. Before there is a best version,
it checks the answers and prints the speed. It logs nothing, and it tests neither the proof nor the C++ functions.

Writes: build output only. Exit code: 0 when the measurement worked, **whichever version won**. 1 for wrong answers, a
limit that was missed, or an error. Time: under half a minute for the first version, up to two minutes for a comparison.

## Sign

### `mil review <app>/mil.json`
Writes `SPEC_REVIEW.md`, the page to read before you sign: every definition of the spec with an English sentence beside
it, the worked examples, the wrong versions that the spec rejects, and the signed files word for word. Exit code: 0 or 1.

### `mil freeze <app>/mil.json "<who>"`
Signs the spec and the goal. `<who>` is your name, for the first line of `spec.lock`. It refuses if the spec changed after
`mil review`, if the goal cannot be used, or if there is a `spec.lock` already.

It prints the **lock id**. Keep that outside the app, where an agent cannot write: in your notes or a CI setting. Anyone
who can write to the folder can rewrite `spec.lock`, and only the id shows that.

Writes: `spec.lock`. Exit code: 0 or 1.

### `mil check-lock [--lock <id>] <app>/mil.json`
Are the signed files unchanged? With `--lock`, it also checks that `spec.lock` is the one whose id you kept. Exit code: 0
or 1. Time: about a second.

## Audit

### `mil audit --lock <id> <app>/mil.json`
The release check, against the lock id that you kept. It copies the app to a temporary folder, fetches the dependencies
again and builds everything there. Then it runs what `mil check` runs, with the stricter proof checker, and also the
self-test, the bridge test, and the finished program against its goal. [GUARANTEES.md](GUARANTEES.md) says what a pass
shows and what it does not.

| Form | When |
|---|---|
| `mil audit --lock <id> mil.json` | for a release, and in CI |
| `mil audit mil.json` | checks the same, and prints the lock id for you to compare |
| `mil audit --allow-unfrozen mil.json` | while you develop, before anything is signed. If there is a `spec.lock`, it is checked all the same |

Writes: `.lake/audited/`, with the programs that it built and their hashes in `SHA256SUMS`. **Ship those.** Each audit
first deletes what an earlier one left there. Exit code: 0 for `AUDIT PASSED`, else 1. Time: two to four minutes for
the starter; the Counter example, with its self-test, took about five.

### `mil report [--locks <file>] [<part's folder> …]`
One report for a project with several proven parts. Run it in the project's main folder: it runs `mil audit` on every folder
in `rules/`, one after the other, and prints Markdown. `mil report > REPORT.md` keeps it.

For each part it lists what is proven, what is tested and what was measured, in the words of the audit, and the programs to
ship. At the end it says what nobody checked, such as whether the app calls the parts. It does not run the app's own tests.

| It starts with | Meaning | Exit code |
|---|---|---|
| `PASSED` | every audit passes, and every part is signed with the lock id in your file | 0 |
| `Signed, but not compared` | every audit passes and every part is signed; you gave no lock ids | 0 |
| `NOT APPROVED` | every audit passes, and at least one part is not signed | 0 |
| `FAILED` | an audit fails, a lock id is wrong or missing, or `rules/PICKS.md` names a part to prove that is not there | 1 |

**For a release, and in CI, use `--locks`.** The file has one line for each part, `rules/<part> <lock id>`, and belongs outside
the project. With it, an unsigned part also fails. Each audit's full output is in `rules/<part>/.lake/report.log`. Time: one to
four minutes for each part.

## Maintain

### `mil upgrade [--apply] <app>/mil.json`
Moves an app to the version of this framework. Without `--apply`, it only prints what would change. Signed files change,
so an upgraded app needs a new review and signature; the old lock is kept as `spec.lock.v1`, `spec.lock.v2` and so on.
[COMPATIBILITY.md](COMPATIBILITY.md) says when you need this. Exit code: 0 or 1.

### `mil comparator [--paranoid] <impl_dir> <config.json>`
The proof checker of `mil judge`, for a built package that has its own configuration and no `mil.json`. MakeItLean's own
tests use it.

## Short or full output

On a terminal, `improve`, `bench`, `native`, `check`, `judge`, `audit` and `doctor` show the steps, a few graphics and the
verdict. Into a pipe or a file, in CI and for an agent, the same commands print everything. The exit code is the same.

| To get | Write |
|---|---|
| the full output on a terminal | `mil --verbose <command> …`, or set `MIL_OUTPUT=full` |
| the short output in a pipe | `mil --short <command> …`, or set `MIL_OUTPUT=short` |

The short output ends with the name of a file in the app's `.lake/mil/` that has the full output. The newest 20 are kept.
`doctor` saves none, and neither does `improve --restore`, which always prints its full output. If you stop a command with
Ctrl-C, the exit code is 130.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | It worked, or it passed. For `mil improve`: this version is now the best one |
| 1 | It failed, or was refused. For `mil improve`: this version was not kept |
| 2 | `mil` does not know this command, or its arguments are in the wrong place |
| 130 | You stopped it with Ctrl-C (short output) |

## How to read the output

### The three kinds of evidence
`mil check`, `mil native`, `mil improve` and `mil audit` end with lines that say how sure each result is. `measured` comes
only from `mil audit`; `mil improve` shows two bars instead.

| Short output | Full output | Meaning |
|---|---|---|
| `proven` | `proven: … is …` | which function was proven to be which function of the spec, for every input that the contract covers. A `NOTE: … is proven only where: …` names the conditions |
| `tested` | `tested, not proven: …` | a C or C++ function or the bridge agreed with the spec on the inputs that were tried. For the whole program these are the workload's |
| `measured` | `measured, not proven: …` | the speed of the program, on this machine and your workload |

**Planted bugs.** `12 of 13` means that the comparison noticed 12 of the 13 bugs that `mil` put into the code. Look at each
line that says `not noticed`. Often such a change makes no difference to any answer: `<` or `<=` between two equal numbers,
for example. If it would change an answer, give the test inputs that reach it, in `cases.py`.

**`uses it: 4 of the 7 noticed bugs are in code that both share`** is about a function that is one step of the design. It
says how much of what was tested is also in the code of the whole function. A low number means that most of the step's test
says little about the program.

**`not tied to a design`**, `no step of the design matched` and `the design was too slow for longer ones` say what was not
compared. They are not failures. [OPTIMIZE.md](OPTIMIZE.md) explains them.

**Lines with `!`** are warnings and notes. They never change the exit code, but read them: some say that the result is no
release check.

### Verdicts of `mil improve`
The first column is what `IMPROVEMENTS.md` says. On a terminal, the same word is in capitals.

| Verdict | Meaning | Exit code |
|---|---|---|
| `start` | the first version, or the first that meets a changed goal: the one to beat | 0 |
| `kept` | right, within the limits, and better in two separate series | 0 |
| `correction` | a repair, from `--correct` | 0 |
| `small gain` | really better, but by less than `min_gain_percent` in `goal.json` | 1 |
| `inconclusive` | the noise was too large to tell, or the second series did not confirm the first | 1 |
| `dead end` | no difference that could be measured, or slower | 1 |
| `rejected` | wrong answers, over a limit, or a function that does not use the step that `native.json` names | 1 |

A change that does not compile or could not be tested gets no row, because that says nothing about the idea. Too few
planted bugs noticed counts as "could not be tested".

`-82.6%` with a 99% interval of `-84.7% to -80.2%` means that the measure most likely changed by an amount in that range,
on this machine and this workload. If the range includes zero, there may be no difference at all.

`mil bench` uses other words for the same comparison: `better`, `worse`, `unclear` (inconclusive), `small` (a small gain)
and `none` (no clear difference).

### Verdicts of `mil audit`

| The last line says | Meaning |
|---|---|
| `AUDIT PASSED (spec lock <id>, the signed-off id)` | everything passed, for the spec that you signed. The only verdict for a release |
| `AUDIT PASSED (spec lock <id>; not checked against a signed-off id: …)` | everything passed, but compare the id with the one you kept |
| `AUDIT PASSED (UNFROZEN SPEC)` | everything passed, but nobody signed the spec |
| `… -- PROGRAM NOT CHECKED: <name>` | added to one of the above: `impl/` also builds a program that no check looked at |
| no `AUDIT PASSED` | it failed. The lines above say why |

On a terminal, only the first one is green, and only without `PROGRAM NOT CHECKED`.
Lines before it can say `NOT SIGNED: <file>`: the audit used that file, and your signature does not cover it.

The line `measured, not proven` also says which version of the program this is: `idea 2 in IMPROVEMENTS.md`, `never
compared with another`, or `NOT the version kept last`.

## The files of an app

What `mil init --fast MyProg myprog` creates, and what the commands add. **Signed** means that `mil freeze` puts the file's
hash in `spec.lock`. These are the files that `lock_files` in `mil.json` lists, and always `mil.json`, `lakefile.lean`,
`lean-toolchain` and `lake-manifest.json`.

| File | What it is | Signed? |
|---|---|---|
| `REQUIREMENTS.md` | what the program must do, in English | yes |
| `MyProg/Spec.lean`, `MyProg/Spec/` | the spec: the rule, facts about it, and what has to be proven | yes |
| `goal.json`, `goal/workload.py` | what "best" means, and the use it is measured on | yes |
| `mil.json` | which files are the spec, which functions are open, what the audit covers | yes |
| `lakefile.lean`, `lean-toolchain`, `lake-manifest.json` | how the spec is built, with which Lean and which dependencies. The first build writes the last one | yes |
| `MyProg/SpecCritic/` | wrong versions that the spec must reject | no |
| `impl/` | the design and its proof. `impl/fill.json` says which function fills which open one | no: `mil` checks the proof |
| `native/` | the C and C++. `native.json` lists the functions to test, `program.json` how the program is built, `cases.py` special inputs | no: `mil` tests it |
| `TRUST.md` | what each requirement rests on | no: `mil` checks its rules |
| `ci/mil-audit.yml` | a workflow for GitHub Actions, to copy | no |

Apps from the other templates differ in this:

| File | Apps | Signed? |
|---|---|---|
| `bridge/Check.lean`, `bridge/cases.py` | `--pure`, `--lib`: how the bridge's answers are judged | yes |
| the rest of `bridge/` | `--pure`, `--lib`: the program that other software calls | no: `mil audit` tests it |
| `impl/<App>Impl/Shell.lean`, `Text.lean` | no flag: the command-line program | no: the self-test tests it |
| `impl/<App>Impl/Oracle.lean` | no flag: written by `mil`. Do not edit it | no: it must be exactly what `mil` writes |

Files that the commands write:

| File | Written by | Commit it? |
|---|---|---|
| `spec.lock` | `mil freeze` | yes |
| `SPEC_REVIEW.md` | `mil review` | yes, so that others can read what was signed |
| `IMPROVEMENTS.md` | `mil improve` | yes. Never edit it |
| `native/mil_native.h` | `mil native`, `mil check`, `mil improve` | yes: `mil audit` refuses an app without the right one |
| `impl/<App>Sol/Holes.lean` | `mil solution`, `mil judge`, `mil check` | either way: it is written again each time |
| `.mil/versions/`, `.mil/before-restore/` | `mil improve` | no. This is where `--restore` finds the best version |
| `impl/.mil/selftest.json` | `mil selftest`, `mil audit` | no |
| `.lake/mil/*.log` | the short output | no |
| `.lake/audited/` | `mil audit` | no: ship these programs |

The templates' `.gitignore` leaves out `.lake/` and `.mil/`.

## Environment variables

| Variable | What it does |
|---|---|
| `MIL_OUTPUT` | `short` or `full`: which output you get, instead of asking whether this is a terminal. `--short` and `--verbose` win over it |
| `NO_COLOR` | any value that is not empty: no colors in the short output |
| `TERM=dumb` | full output, also on a terminal |
| `LC_ALL`, `LC_CTYPE`, `LANG` | `C` or `POSIX`: plain characters instead of the graphics |
| `MIL_HOME` | the MakeItLean checkout to use. Without it, `mil` uses the one it was built in |
| `MIL_GIT_URL` | where a new app fetches the framework from. Without it: the checkout's `origin` |
| `MIL_GIT_REV` | the commit of the framework that a new or upgraded app names. Without it: the checkout's `HEAD` |
| `MIL_KEEP_JUDGE` | set: `mil judge` and `mil audit` keep the temporary copy that the proof checker used, and print where it is |
| `MIL_KEEP_AUDIT` | set: `mil audit` keeps its clean copy of the app, and prints where it is |
| `MIL_IMAGE` | for `tools/mil-docker`: the name of the container image, `makeitlean` without it |

The sandbox passes none of your environment variables on to the design, the C and C++ or the workload.
`MIL_DESIGN_BOX`, `MIL_PROGRESS`, `MIL_ORACLE_COVERAGE` and `MIL_PROTECTED_READS` belong to MakeItLean's own scripts: do not
set them.
