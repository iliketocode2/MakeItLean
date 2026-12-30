# From an idea to a signed, audited program

You have done the [first run](START.md) and now want to build something of your own. An AI coding agent writes most of it.
You decide what is right, and `mil` checks the agent's work.

| Step | Who does it | What comes out |
|---|---|---|
| [Pick the part and a template](#2-pick-the-part-and-the-template) | you | a new app folder |
| [Requirements](#3-approve-the-requirements) | the agent writes, **you approve** | `REQUIREMENTS.md` |
| [The rule](#4-approve-the-rule) (and the goal, for a fast program) | the agent writes, **you approve and sign** | `spec.lock` and a lock id |
| The code and its proofs | the agent | `impl/`, and `native/` for C or C++ |
| [The audit](#5-check-and-audit) | `mil`; you read the result | `AUDIT PASSED`, and the program to ship |

The *rule* is the correct answer written in the simplest way, in the language Lean. The framework also calls it the
*spec*. `mil` can check that the code follows the rule. It cannot know whether the rule is what you wanted, which is why
the two approvals are yours.

This guide covers every kind of app. For more on one subject:

- making a program fast: [OPTIMIZE.md](OPTIMIZE.md)
- calling the result from an existing application, and CI: [INTEGRATION.md](INTEGRATION.md)
- what an audit shows and what it can miss: [GUARANTEES.md](GUARANTEES.md)
- every command and flag: [COMMANDS.md](COMMANDS.md)

MakeItLean is a research prototype. So far it has been used only on its own examples, on Linux and WSL.

## 1. Install

**Linux or WSL:**
```bash
curl -sSfL https://raw.githubusercontent.com/leanprover/elan/master/elan-init.sh | sh -s -- -y --default-toolchain none
. "$HOME/.elan/env"
sudo apt-get install -y bubblewrap python3 git g++
git clone https://github.com/iliketocode2/MakeItLean.git ~/MakeItLean
cd ~/MakeItLean/cli && lake build
export PATH="$HOME/MakeItLean/cli/.lake/build/bin:$PATH"
mil doctor
```
`mil doctor` checks every requirement and prints the fix for what is missing. Run it again whenever something behaves
oddly.

On Ubuntu 24.04 it may report that bubblewrap, which isolates the code being checked, cannot create a sandbox. The fix it
prints (`sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0`) changes a security setting for the whole system.
If you would rather not do that, use the container.

**The container, for macOS, Windows, or a Linux host you don't want to change:**
```bash
git clone https://github.com/iliketocode2/MakeItLean.git && cd MakeItLean
docker build -t makeitlean .
cd /path/to/your/project
/path/to/MakeItLean/tools/mil-docker mil doctor     # any command; without one you get a shell
```
Your current directory appears in the container as `/work`, and `mil`, Lean and the compilers are installed there. Two
things to know:

- The container is tested on Linux with Docker. Docker Desktop on macOS runs the same Linux image, but we have not tested
  it yet.
- The image has no coding agent in it. An app made in the container refers to the framework at `/opt/MakeItLean`, a path
  that exists only there, so the agent has to run in the container too.

## 2. Pick the part, and the template

### Which part of a larger system fits
Don't start with a whole application. Look for one function that takes all it needs as input, has one right answer, and
matters because it is slow or because a mistake would hurt. Take a posting board with user accounts:

| Part of the board | Fits? | Why |
|---|---|---|
| Building a user's feed: which posts, in what order | yes | a clear right answer, and it runs on every visit. [`examples/feed`](../examples/feed) does this |
| Ranking posts by likes and age | yes, once you have fixed the formula | `mil` can check that the ranking follows your formula, not that readers like it |
| "May this user edit or delete this comment?" | yes | a small rule where a wrong answer hurts |
| Logins, passwords, sessions | no | use a maintained library. The risk is in storage, networking and cryptography |
| Pages and forms | no | "looks right" is not a rule you can write down |
| The database | no | use an existing one. Code that mostly waits for a database gains little here |

The rest of the board stays ordinary code. It reads the data, passes it to the checked function and uses the answer
([INTEGRATION.md](INTEGRATION.md)).

It is worth the effort only if someone on your side will read the rule, and if you can wait: a check takes minutes, not
seconds.

### Which template
| Your part | Command | What you approve |
|---|---|---|
| Must be fast | `mil init --fast --agent claude MyProg myprog` | a plain rule, and a goal that says what "fast" means. A faster design is proven equal to the rule; the C++ is tested against both ([OPTIMIZE.md](OPTIMIZE.md)) |
| One function that must be right | `mil init --pure --agent claude MyFn myfn` | which inputs are allowed, and what a correct result is |
| Several related functions | `mil init --lib --agent claude MyLib mylib` | a simple version of each function; the real code is proven equal to it |
| A command-line program that keeps data on disk and survives crashes | `mil init --agent claude MyApp myapp` | the data it holds, what each command does to it, and how it is stored |

There are no templates yet for other kinds of program, such as in-memory services, tools that process files, or servers
that write several times per request.

The first name is made of letters and digits. The second is the new folder. Create it inside your own repository and
outside the MakeItLean checkout: the app then names the exact framework commit it was made with, so that everyone builds
the same thing. That commit must be one that others can fetch, and `mil doctor` tells you if it is not.

### Start the agent
Start it in the app's folder, so that it finds its instructions, and describe what you want in a paragraph. Include an
example or two with the exact answer.

- **Claude Code** (`--agent claude`) gets a `CLAUDE.md`, separate roles for the author, the critic, the implementer, the
  prover and the auditor, and hooks that stop it from editing files you have signed.
- **Codex** (`--agent codex`) gets an `AGENTS.md`. There are no hooks, so nothing stops it from editing a
  signed file; `mil check-lock` and `mil audit` notice the change afterwards. If Codex runs commands in a sandbox of its own, run `mil` outside it.

An agent with your permissions can do whatever you can. Run it under an account that cannot reach what you cannot afford to
lose.

## 3. Approve the requirements

The agent writes `REQUIREMENTS.md`, asks for your approval, and should write no Lean before you give it. Check that:

- **Everything you care about has an ID** (R1, R2, …) and at least one worked example with exact inputs and outputs.
- **Every `[DECIDE]` is answered.** The agent marks what your description left open. Answer each one yourself.
- **Limits are stated:** sizes, largest values, and what happens at the limit (refused? cut off?).
- **Errors are stated:** which exist, their exact text, and which one wins when several apply.
- **What is left out is listed.** Nothing checks what the requirements don't mention.

Look hardest at ties. "Newest first" does not say what happens to two posts of the same second. Approve when you would be
content with a program that does exactly this and nothing more.

## 4. Approve the rule

The agent now writes the rule in Lean, and wrong versions of it to see whether they get caught. `mil review mil.json`
puts all of it on one page, `SPEC_REVIEW.md`. Read that page before you sign.

### How to read a rule without knowing Lean
This is the rule of the `--fast` starter, from `MyProg/Spec/Model.lean`. The task: given a series of measurements, such as
water levels, how far did they ever rise?

```lean
/-- English: How far the highest of the later readings is above `start`, or 0 if none is higher. (`r - start` is 0
when `r` is lower.) -/
def riseAbove (start : Nat) (later : List Nat) : Nat := later.foldl (fun best r => max best (r - start)) 0

/-- English: The largest rise from a reading to a later one, or 0 if the readings never rise. -/
def largestRise : List Nat → Nat
  | [] => 0
  | r :: later => max (riseAbove r later) (largestRise later)
```

| Lean | Read it as |
|---|---|
| `/-- English: … -/` | A comment, and one is required on every definition. It is what the author *meant*; the line below it is what you *sign* |
| `def riseAbove (start : Nat) (later : List Nat) : Nat :=` | A function named `riseAbove`. It takes a number and a list of numbers, and returns a number. `Nat` is a whole number from 0 up |
| `later.foldl (fun best r => …) 0` | A loop over `later`. `best` starts at 0, `r` is the current reading, and each pass gives the new `best` |
| `max best (r - start)` | Keep the larger of the best so far and this rise |
| `def largestRise : List Nat → Nat` | A function from a list of numbers to a number |
| `\| [] => 0` | Case one: the list is empty. The answer is 0 |
| `\| r :: later => …` | Case two: a first reading `r`, then the rest, called `later` |
| `max (riseAbove r later) (largestRise later)` | The best rise that starts at `r`, or the best one in the rest, whichever is larger |

Now try it by hand on `[9, 3, 8]`. From 9, nothing later is higher: 0. From 3, the 8 is 5 higher: 5. From 8, nothing
follows: 0. The largest is 5, which is what the requirements say.

A few things in Lean differ from what you may expect, and they are where a rule goes wrong unnoticed:

- With `Nat`, `3 - 5` is `0`, not `-2`. The rule above uses this on purpose. For negative numbers the type is `Int`.
- `7 / 2` is `3`, and `5 / 0` is `0`. Neither is an error.
- `Nat` has no largest value, but C++ integers do. The requirements should say how large the inputs can be.

### Let examples do the work
Lines that begin with `#guard` are examples that Lean evaluates whenever the rule is built:

```lean
#guard largestRise [5, 2, 4, 9, 1, 6] == 7
```
This is the best check for someone who doesn't write Lean. Think of an awkward input, work out the answer on paper, and
have it added. If the rule disagrees, the build stops. This is the result of a wrong guess, `#guard largestRise [3, 1, 2] == 2`:

```
error: MyProg/Spec/Properties.lean:14:0: Expression
  largestRise [3, 1, 2] == 2
did not evaluate to `true`
```
Then either your expectation or the rule is wrong, and it is worth knowing which.

### The promise the code must keep
`Contract.lean` says what will be proven:

```lean
def Impl.largestRise (readings : List Nat) : Nat := sorry

theorem impl_largestRise_ok (readings : List Nat) : Impl.largestRise readings = largestRise readings := sorry
```
`Impl.largestRise` is an empty slot for the real code (a *hole*). The theorem below it is the promise about that code (an
*obligation*): for every list of readings, its answer equals the rule's. `sorry` is Lean's word for "not done yet". It
belongs in this file, because the code and the proof come later; an audit cannot pass while either is missing. Lean
prints a warning about it, which is expected here.

A weak promise is the most expensive mistake to miss. "The result is never larger than the largest reading" would also be
kept by code that always answers 0. Look for `=` between the slot and the rule, or for a condition that only the right
answer meets.

### Before you sign
On the review page, check that:

- each requirement appears in a definition, a theorem or an example. One that appears nowhere is not guaranteed;
- the English matches the Lean for the definitions that matter most. Ask the agent to explain any line you are unsure of;
- your worked examples are there, with your numbers;
- the wrong versions (under *Spec critic*) include the mistakes you can imagine. If one is missing, ask for it;
- for a fast program, the goal and its workload are what you mean ([OPTIMIZE.md](OPTIMIZE.md#2-the-goal)).

The page ends with the signed files word for word. That text is what you sign, whatever the English says.

### Sign
Do this yourself:
```bash
mil review mil.json                # again, if anything changed since you read the page
mil freeze mil.json "your name"
```
`mil freeze` refuses if the page no longer shows the current text. It records the files in `spec.lock` and prints a **lock
id**. Keep that id where the agent cannot write, such as your notes or a CI setting. An agent that can write to the folder
could change the rule and make a new lock to match; the id you kept is how the audit tells that lock from yours.

## 5. Check and audit

The agent now writes the code and the proofs. These are the commands it uses, and you can run them at any time:

| Command | What it does |
|---|---|
| `mil check mil.json` | the check to run while working. It leaves out the signature, the slowest proof checker, the test of a command-line program and the test of the bridge, and it does not run or measure a fast program. Never a release check |
| `mil audit --lock <id> mil.json` | the release check, on a clean copy of the app |

For the `--fast` starter an audit took just under four minutes on one laptop. On a terminal you see the steps and the
verdict, and the last line names the file with the full output. In a pipe or in CI you get all of it.

When it prints **AUDIT PASSED**:

1. **Read the lines above the verdict.** `proven`, `tested` and `measured` are three different things: true for every
   input, true for the inputs that were tried, and a number from one machine.
2. **Read `TRUST.md`.** It lists each requirement and what it rests on, including what is only trusted. `mil` checks that
   the proofs it names exist. Whether a proof is about that requirement is for you to judge.
3. **Ship the programs in `.lake/audited/`.** They were built from the files that were checked.

Without `--lock` the audit still runs, and prints the id it found for you to compare. An app that was never signed is
refused, unless you pass `--allow-unfrozen` for a trial run. That verdict says `UNFROZEN SPEC` and is not a release check.

An audit is built to stop an agent that cuts corners, not a determined attacker. [GUARANTEES.md](GUARANTEES.md) lists what
it can miss.

## 6. Change something, or upgrade

**The code only.** Change it and audit again. Your signature covers the rule, not the code.

**The requirements or the rule.** Go back to step 3: a new version of the requirements, your approval, then the rule. Once
you have signed, `mil audit`, `mil bench` and `mil improve` refuse a changed file (`spec.lock MISMATCH`). `mil check` does
not look at the signature. If the change is wanted, you sign again:
```bash
mv spec.lock spec.lock.old         # keep the old one
mil review mil.json                # read the page
mil freeze mil.json "your name"    # prints a new lock id: update it wherever you kept the old one
```
If you did not want the change, restore the file from git.

**A new version of the framework.** `mil upgrade mil.json` shows what would change, and `--apply` does it. Signed files
change, so you have to sign again. See [COMPATIBILITY.md](COMPATIBILITY.md).

**A new version of Lean** (for maintainers of the framework). `python3 -I tools/bump_toolchain.py v4.X.Y` lists every
`lean-toolchain` that would change and every file that names the old version. `--apply` changes those that are not signed;
then run `tests/all.sh` and fix what the new Lean breaks. The `lean-toolchain` of a signed app is in its `spec.lock`, so
moving it (`--frozen-too`) keeps the old lock as `spec.lock.v<N>` and needs a new signature. Use stable releases only.

## 7. When `mil` stops

Read the lines under the verdict first; the full output is in the file named last. Then look the message up in
[TROUBLESHOOTING.md](TROUBLESHOOTING.md).

Most failures are the agent's to fix: a proof that is not finished, a test that found a difference. Three need you:

- `spec.lock MISMATCH`, or a lock id that `differs from the signed-off id`: a signed file changed. Find out who changed
  it, and why, before you do anything else.
- `NOT SIGNED: …` next to a passed audit: that file decides something, and your signature does not cover it. Read it, or add
  it to `lock_files` in `mil.json` and sign again.
- `PROGRAM NOT CHECKED: …` next to a passed audit: the proofs hold, but nothing looked at that program. Don't ship it on
  the strength of the audit.

If the agent proposes to change the rule or the goal so that a check passes, treat it as a new request. Ask what the old
text got wrong.

### Messages about building and checking the code
These are for whoever writes the Lean code, which is usually the agent. [TROUBLESHOOTING.md](TROUBLESHOOTING.md) has the
rest.

| `mil` says | What it means | What to do |
|---|---|---|
| `build script check: …` | a `lakefile.lean` holds something other than plain declarations, which could run code, or `srcDir`, which could give a module two sources | keep to `package`, `lean_lib` and `lean_exe` with literal `roots`, `globs`, `root`, `exeName`, `supportInterpreter`, `packagesDir`, `leanOptions`, `version`, `description` or `keywords`. Put C code or build logic in a dependency of the spec package |
| `dependency check: …` | the implementation's build setup differs from the spec's | restore `impl/lakefile.lean` (it requires only the spec package) and run `lake update` in `impl/` |
| `Verified-code audit FAILED: implemented_by / extern / partial …` | proven code would run something other than what was proven | remove the construct from that code |
| `Compiled-code check FAILED: csimp / implemented_by / extern / opaque …` | a module of the implementation uses a feature that can make the program run other code than the proven code, even if nothing seems to use it | write the function so that it is proven as it runs. I/O and `partial` loops belong in the shell (the part that reads and prints); C code belongs in a dependency of the spec |
| `recursion: no proof that the compiled code of f is f` | Lean could not show that a recursive function equals its compiled form. The note above it says why | simplify the recursion, or split the function; drop `@[irreducible]` from a structurally recursive one |
| `opaque/partial: …instBEq….beq` | `deriving Repr, BEq, Hashable` on a type nested in a `List` or `Array` of itself makes `partial` functions | write that instance by hand, or derive it in the shell |
| `Lean's own library: module …` | the module, or one it imports, loads `Lean.Environment` | import the part you need (`Std`, `Lean.Data.Json`). Custom elaborators and tactics belong in a dependency that `impl/` does not import |
| `must declare exactly one lean_exe with root …` / `same exeName` | the self-test cannot tell which program is the shell and which is the oracle, the program that answers with the rule | one `lean_exe` for `<App>Impl.Shell` and one for `<App>Impl.Oracle`, each with its own `exeName` |
| `Contract gate FAILED` | the holes or obligations in the rule differ from those in `mil.json` | correct the one that is wrong before you sign |
| `Shell-helper gate FAILED: the shell runs […]` | a function in a proven module (such as `Core.lean`) is used by the shell and by no proven code, so nothing checks it | move it to the shell: `Text.lean`, `Shell.lean` or a new file |
| `Oracle.lean is generated by mil … differs` | the oracle was edited, or the type names in `mil.json` changed | `mil oracle mil.json`. Never edit the oracle by hand |
| `Coverage gate FAILED: never reached by the generator: …` | the random test never sends that command, or never sees that answer | extend `impl/tests/gen_commands.py`, or explain in `TRUST.md` why no test can reach it |
| `Unproven-theorem gate FAILED` | a theorem that the shell or the oracle is built with, or any definition in `impl/`, rests on `sorry` or another axiom | prove it or remove it (the shell needs no theorems) |
| `REQUIREMENTS.md states R7, but no row says what it rests on` | the trust table leaves a requirement out | add the row, with an honest status |
| `… is not a known legacy audit` | the app is from before version 0.6.0 | `mil upgrade` |
