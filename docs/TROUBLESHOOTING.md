# Troubleshooting

Find the message that you see, then read what it means and what to do. `…` stands for a part that differs from case to
case. [COMMANDS.md](COMMANDS.md) explains the commands.

Three things to try first:
1. **`mil doctor`** checks this machine, and prints the fix for what is missing.
2. **The full output** has the first error, which is often not the last line. On a terminal, the last line of `mil` names the
   file. Or run the command again as `mil --verbose <command> …`.
3. **`mil check mil.json`** says which step fails.

| Where you are | Go to |
|---|---|
| installing | [The machine](#the-machine-mil-doctor) |
| a new app | [`mil init`, and the first build](#mil-init-and-the-first-build) |
| the proof | [The design and its proof](#the-design-and-its-proof) |
| C and C++ | [The C and C++ parts](#the-c-and-c-parts) |
| the goal, speed | [The goal, and measuring](#the-goal-and-measuring) |
| `spec.lock` | [Signing](#signing) |
| a release | [The audit](#the-audit) |

## The machine: `mil doctor`

**`FAIL  bubblewrap sandbox: cannot start (…)`**
The checks run in a sandbox, and this system does not let it start. The message names the cause for each system:
- **Ubuntu 24.04** does not let ordinary programs create a sandbox of this kind. The fix that `mil` prints is
  `sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0`. It changes a security setting of the whole system, and
  lasts until the next restart. If you would rather not, use [the container](GUIDE.md).
- **In Docker**, start the container with `--security-opt seccomp=unconfined --security-opt apparmor=unconfined`.
  `tools/mil-docker` does that.
- **Inside another agent's sandbox**, such as Codex's, run `mil` outside it.

**`FAIL  lake: not on PATH. …`**
Lean is not installed, or this shell does not find it. The message has the command that installs it. After that, open a
new shell.

**`FAIL  python3: … is too old (3.9 or later)`**
Install a newer Python.

**`WARN  gcc and g++: missing, or without the sanitizer libraries: …`**
You need these only for an app with C or C++: `sudo apt-get install -y g++` on Ubuntu.

**`WARN  Lean toolchain: … not installed yet; the first `lake build` downloads it …`** and
**`WARN  node: …`**
Nothing to do. Node is only for apps with a TypeScript shell.

**`WARN  framework commit: … is on no remote branch: …`** and
**`WARN  framework checkout: has uncommitted changes: …`**
These matter only if you changed MakeItLean itself. See the next section.

**`MIL_HOME=… is not a MakeItLean checkout (no lean/MakeItLean/Gates.lean)`**
The variable `MIL_HOME` points to another folder. Correct it, or unset it: `mil` then uses the checkout that it was built
in.

## `mil init`, and the first build

A new app does not contain MakeItLean. Its build files name one commit of it, and the first build fetches that commit.

**`warning: commit … is on no remote branch; push it, or `lake update` cannot fetch it`**
Your MakeItLean checkout has a commit that its repository does not have. Later, the first build ends with
`not our ref …` and `` `lake update` failed (exit 1) ``. Do one of these, then create the app again:
- go to a released version (`git checkout <tag>`), and build `mil` again;
- push the commit;
- to try something on this machine only, set `MIL_GIT_URL` to the path of the checkout.

**`warning: … has uncommitted changes; the app pins commit …, which does not have them`**
The app gets MakeItLean as it is in that commit, without your changes. Commit them first if the app needs them.

**`… already exists`**
`mil init` never writes into an existing folder. Choose another name.

**`…: an app's name is made of letters and digits, a letter first (such as RouteFinder)`**,
**`… is a word of the Lean language: choose another name`** and
**`… is the name of a module the app uses: choose another`**
The name becomes part of the Lean code. `MyProg` works; `my-prog`, `End` and `Main` do not.

**`waiting for another build in …`**
Another `mil` is building the same package. This one goes on when that build is done. The file `.lake/mil-build.lock` stays
there afterwards and blocks nothing, so do not delete it.

**The first command takes minutes.** It fetches and builds the framework. Later ones do not.

## The design and its proof

**`warning: …/Spec/Contract.lean:13:4: declaration uses `sorry``**
Expected, in this file. `sorry` is Lean's word for "left open". The contract names the function that your design has to
provide, and what must be proven about it, and leaves both open on purpose. `mil` fills them in from `impl/` and checks the
result. On a terminal, `mil` leaves these lines out. **The same warning for a file in `impl/` is not expected**: a proof is
missing there.

**`error: … omega could not prove the goal`**, **`error: unsolved goals`** or another `error:` in `impl/…/Proofs.lean`
The proof does not go through. Either the design is wrong, or the proof does not show enough. `mil` cannot tell which.
Compare the design with the rule on small inputs first: put a line such as `#guard design [3, 1, 4] == rule [3, 1, 4]` into
a file in `impl/`, with your own names, and run `mil build mil.json`. If the two differ, correct the design. If they agree,
work on the proof. Do not change the rule to make the proof easier: the rule is what you signed.

**`` `lake build` failed (exit 1) in the implementation's sandbox (only impl/.lake is writable, no network; …)``**
The design does not compile. The first `error:` line above says why. If the error is about a file system that is read-only,
or about the network, the code tries to do more than compile.

**`REJECTED:`** and lines that start with `error`
The independent checker does not accept the proof. `sorryAx` in the text means that something is still open. If it says
that a statement does not match, a theorem says something else than the signed one: restore the statement.

**`REJECTED, but with no verdict: the checker's sandbox or environment failed, not the proofs. …`**
Nothing is known about the proof. Run `mil doctor`.

**`mil.json lists … in `holes`, but …/fill.json has no term for it (it has: …). Is it the old name in one of the two?`**
You renamed a function in one place only. The names in `mil.json`, `impl/fill.json` and the contract have to agree.

**``Unknown identifier `…` ``** in `MyProgSol/Holes.lean`
`mil` writes that file from `impl/fill.json`, whose values use the argument names of `Contract.lean`. You renamed an
argument in the contract only: rename it in `fill.json` too.

**`WRONG ANSWERS … wanted '4' …`** for the series `[1, 5]`, with a rule of your own
The starter's `goal/workload.py` has one answer of its own. Set `ANSWER` at the top to your rule's answer for `EXAMPLE`.

**`spec critic: … is missing. …`** or **`spec critic: no `#guard` in …`**
Nobody has tried yet to break the spec. Add at least one wrong version that the spec rejects, in `<App>/SpecCritic/`.

**`Trust rules FAILED (TRUST.md):`**
`TRUST.md` claims more than its evidence, uses a status that does not exist, or leaves out a requirement. The lines below
name the row. The statuses are in [GUARANTEES.md](GUARANTEES.md#the-statuses-in-trustmd).

## The C and C++ parts

**`… is not … (as it ships):`** or **`(with memory checks):`**, with `input:`, `Lean:` and the function's name
A wrong answer. The three lines show the input, the right answer and what your code did. `with memory checks` can also mean
that the code reads or writes outside its memory, or reads memory that nothing was written to. Correct the code.

**`… NOTE: … is too slow, or too deep, for arrays of 70000 elements, so none that long were tried`**
Your rule takes more than 20 seconds for such inputs, or runs out of stack. That is no fault: a rule should be simple, not
fast. But mistakes that show only on long inputs, such as a counter that is too small, then stay unseen. If you name your
design in `native.json` (`design`), it answers those inputs instead. The message then ends with `so the design must answer
those`, and there is nothing to do.

**`… NOTE: the design … is too slow, or too deep, for arrays of … elements, so it answers none that long`**
The design is slow in Lean, too. Longer inputs were not tried. The verdict says up to which length the test went.

**`not noticed: step.hh:6: `<` to `<=``**
`mil` planted this bug, and no test input showed it. Look at the line. Often the change makes no difference to any answer.
If it does, add inputs that reach it to `cases.py`.

**`… of the planted bugs noticed, below 0.7. Give `cases` that reach the code above, or simplify it`**
Too many planted bugs went unnoticed, so passing the test would say little. Do as the message says. Lowering `min_score`
only hides it.

**`…: no bug could be planted, so nothing says whether the test would notice one. `++` and `--` are never changed: write `count += 1``**
The function has no operator, number or text that `mil` can change. Usually it only calls another file that is not in its
`sources`. List that file, or write `count += 1` for `++count`.

**`…: … does not use it, or not all of it: bugs in … make the step wrong, but not …`**
You named a function as one step of the design (`step_of`), but bugs in it do not change the whole function's answers. So
the whole function does something else, at least on the lines that the message names. Call the step from it. If it does
call the step, give the whole function `cases` that reach those lines, or move a check that can never matter there out of
the step.

**`…: it shares no file with …. Put the step in a header that both have in their `sources``**
The two functions have to use the same code, not two copies of it.

**`…: … is not a hole of the contract. mil.json has: …`**
`design` has to be the name from `holes` in `mil.json`, such as `MyProg.Spec.Impl.largestRise`, not the name of your
function in `impl/`.

**`… takes or gives something else than numbers, truth values, pairs of these and lists of numbers …`**
`mil` cannot hand such a value to C++. Write that step on plain numbers, and prove that it gives the same.

**`…: flag … is not allowed`**
`mil` accepts only these compiler flags: `-O0` to `-O3`, `-Os`, `-std=…`, `-m…`, `-funroll-loops`, `-ffast-math`,
`-fno-…` and `-D…`.

**`native/mil_native.h is not the one for native.json: run `mil native``**
`mil audit` does not write this file, it only compares it. Run `mil native mil.json` once and commit the file.

## The goal, and measuring

**`WARNING: the goal is not signed off (no spec.lock)`**
You measure against a goal that anyone can still change. That is fine while you try things out. Before a result counts,
sign: `mil review mil.json`, read the page, then `mil freeze mil.json "your name"`.

**`… is not in mil.json's lock_files. Whoever can change the goal can win without a better program`**
Add `goal.json` and the workload to `lock_files` in `mil.json`. If the app is signed already, sign it again.

**`…: over the limit: peak_memory_mb is … ({…})`**
The answers are right, but the program misses a limit of `goal.json`. `mil` tries the same inputs again before it says so:
a change is rejected when it misses a limit in two of three runs. Use less of what the limit names. If the limit itself is
wrong, changing it needs a new signature.

**`…: WRONG ANSWERS (seed …): …`**
The finished program gave a wrong answer on the workload. If the C++ functions pass `mil native`, look at the code around
them: reading input, printing, or a function that the program does not call.

**`…: MEMORY ERROR in the whole program, on the workload's input …`**
The program read or wrote memory that it must not, or did something that C++ leaves undefined, such as an overflow of a
signed number. The answers may still be right by luck. The message names the kind of error and the line. Repair it before
you go on; `mil improve --correct` keeps a repair even if it makes the program slower.

**`inconclusive. With this much noise, only a gain above about …% would have shown`** or
**`the first series won, the second did not: …`**
The machine was too busy to tell, or the gain is small. On a laptop, close other programs, plug it in, and let it cool
down. More `rounds` in `goal.json` (at most 60) make the measurement finer; that file is signed, so set them before you
sign. Do not run the same version again and again until it wins: some run will, by luck.

**`…: no clear difference (a gain above about …% would have shown)`**
The idea did not help here, or by less than that. It is logged as a dead end. `mil improve --restore mil.json` puts the best
version back.

**`WARNING: the goal was signed for …; this is …`**
This is another machine than the one in `goal.json`. Results from the two cannot be compared with each other.

**`WARNING: the workload repeats itself: …`** or **`WARNING: the workload asks the same questions for every seed, …`**
A program that remembers old answers would look fast. Make the workload ask new questions each time, using the seed.

**`the change could not be tested, so nothing was logged: …`**
The code does not compile, or `native.json` has a mistake. The rest of the message says which.

**`nothing changed in native/ since that version, so there is nothing to compare`**
Only what the program is built from counts. Changes to `native.json`, `cases.py` and notes do not.

**`the best version, …, is in neither .mil/versions nor the working files. …`**
`.mil/` is not in the repository, so a fresh clone does not have the older versions. Check out the commit whose
`IMPROVEMENTS.md` ends with that version, and run `mil bench mil.json` there once.

## Signing

**`no spec.lock in …: the spec is not frozen (after the user's sign-off: `mil freeze`)`**
Nothing is signed yet. Run `mil review`, read `SPEC_REVIEW.md`, then `mil freeze`.

**`spec.lock MISMATCH: the frozen spec was changed (the files are named above). …`**
A signed file is not what you signed. If nobody meant to change it, restore it from git. If the change is wanted, sign
again, as described next.

**`spec.lock exists: the spec is frozen. …`**
The app has a lock from an earlier signature. To sign a changed spec, the person who signs
1. moves the old lock away: `mv spec.lock spec.lock.old`;
2. runs `mil review mil.json` and reads the page;
3. runs `mil freeze mil.json "<name>"` and keeps the new lock id, also in CI.

If an agent asks for this, look first at what it changed.

**`SPEC_REVIEW.md does not show this spec: a locked file changed after `mil review`. …`**
Run `mil review` again and read the new page. A page from an earlier version of `mil` also has to be made again.

**`spec lock id … differs from the signed-off id …`**
Someone wrote `spec.lock` again after you signed, perhaps to hide a change. Restore the spec and `spec.lock` from the commit
that you signed. If you signed again yourself, use the new id.

**`spec lock: the spec is built from files that mil.json's `lock_files` leaves out: …`**
Your signature would not cover part of the rule. Read those files and add them to `lock_files`. A signed app then needs a new
signature.

**`this app is for framework …, but this mil is …`** or **`… audits apps for framework … or later. Run `mil upgrade …``**
The app and `mil` are of different versions. See [COMPATIBILITY.md](COMPATIBILITY.md).

## The audit

**`no spec.lock: the spec was never frozen. …`**
An audit is for a signed app. While you develop, use `mil check mil.json`, or `mil audit --allow-unfrozen mil.json`.

**`AUDIT PASSED (UNFROZEN SPEC)`** and **`AUDIT PASSED (spec lock …; not checked against a signed-off id: …)`**
Everything passed, but neither is a release check. For that, sign the spec and pass `--lock <id>`.

**`PROGRAM NOT CHECKED: …`**
`impl/` builds a program that no check looked at. The proof is about the function, not about that program. Test it yourself,
or ship the one in `bridge/` ([INTEGRATION.md](INTEGRATION.md)).

**`NOT SIGNED: …`**
The audit used this file, but `lock_files` does not list it, so your signature does not cover it. Read it, or add it and
sign again.

**`clean copy: … is a link or a special file. …`**
The audit copies the files of the app, and a link points to something else. Replace it with the file itself.

**`mil check` passes and `mil audit` fails**
The audit works on a copy that has only the signed files, `<App>/SpecCritic/`, `impl/`, `native/`, `bridge/` and the `.md`
files beside `mil.json`. A file anywhere else is missing there. To look at the copy, run the audit with `MIL_KEEP_AUDIT=1`.

**`selftest: FAILED (…)`**
Only for apps that keep data on disk. The text in brackets says what went wrong:

| Text | Meaning | What to do |
|---|---|---|
| `the shell disagrees with the model` | the program answered something else than the spec, for the commands shown | correct `Shell.lean` or `Text.lean`. If the commands say `restarted here`, an answered command was not on disk yet |
| `the app's own test fails on the unmutated shell` | a test in `impl/tests/` fails. It runs in a sandbox and sees only `tests/` and the two programs | correct the program, or the test if it needs another file |
| `mutation score below the minimum: …` | the tests miss too many planted bugs | write better tests in `impl/tests/` |
| `the differential test could not run` | the generator or the sandbox failed, not the program | read the error, then run `mil doctor` |

**`selftest: an earlier run was interrupted; restore from ….mil-orig first`**
The self-test plants bugs in the source files and puts the originals back at the end. It was stopped before that. Copy
the `.mil-orig` file over the file it is named after, delete it, and run the self-test again.

**`Surviving mutants not explained in TRUST.md:`**
A planted bug that no test noticed has to be named in `TRUST.md`, as `Shell.lean:21`, with the reason why it does no harm.
Better still, write a test that notices it.

## Building and checking the Lean code
These are for whoever writes the Lean code, which is usually the agent.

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
