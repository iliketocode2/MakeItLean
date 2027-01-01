# Make a program fast, and keep it right

A shortcut is only worth taking if it changes no answer. Here you write the right answer down in the simplest way, prove
that a faster design gives the same answers, test the C or C++ against both, and let a stopwatch decide what stays.

| Step | What you get | How sure is it? |
|---|---|---|
| [1. The rule](#1-the-rule) | the right answer, written plainly in Lean | you approve it |
| [2. The goal](#2-the-goal) | what "best" means, on which workload, within which limits | you approve it |
| [3. The design](#3-the-design) | a faster plan that equals the rule | proven |
| [4. The fast parts](#4-the-fast-parts) | C or C++ that follows the plan | tested, not proven |
| [5. Improve](#5-improve) | one idea at a time, kept or dropped | measured, not proven |

`mil` does not find the ideas; you or your agent do. It cannot prove speed, and it does not show that nothing faster
exists.

This page uses the starter from the [first run](START.md): the largest rise in a series of readings. A larger example is
[`examples/feed`](../examples/feed), a small web server that went from about 60 to 3.6 microseconds of processor time per
request (on one laptop, with clients that send 16 requests at a time). [Its log](../examples/feed/IMPROVEMENTS.md) has every
idea that was tried, the failed ones too.

## Put your own rule in the starter

Try the starter first, so that you know what a working app looks like. Then change these files, in this order. Your agent
can write them; **you approve the first three** ([how to read a rule](GUIDE.md#how-to-read-a-rule-without-knowing-lean)).

| File | What to write |
|---|---|
| `REQUIREMENTS.md` | what the program must do, with worked examples |
| `MyProg/Spec/Model.lean` | the rule, in the simplest way |
| `goal.json`, `goal/workload.py` | what "best" means, and the use it is measured on. `answers` in `goal.json` names your rule and its types. In the script, set `ANSWER` to your rule's answer for the series in `EXAMPLE`; the rest that belongs to the example is what `inputs` makes and what `REFUSED` lists |
| `MyProg/Spec/Contract.lean` | the slot for your design (the *hole*), and the promise that it equals the rule (the *obligation*) |
| `MyProg/Spec/Properties.lean`, `MyProg/SpecCritic/` | the worked examples as `#guard` lines, facts that show that the rule says what you mean, and wrong designs that must be caught |
| `impl/MyProgImpl/`, `impl/fill.json` | the design, its proof, and which name fills which hole. Each value in `fill.json` is your function or theorem with the argument names from `Contract.lean`, as in `MyProgImpl.largestRise readings`: if you rename an argument there, rename it here too. `Proofs.lean` shows what a short proof looks like. Import `MyProg.Spec.Model`, not `MyProg.Spec`, which has the open hole in it |
| `mil.json` | `holes` and `obligations`: the new names |
| `native/` | the C or C++. `native.json` lists the functions to test, `program.json` says how the program is built, `cases.py` gives special inputs. `main.cc` reads the input and calls the function by name, so change it too. Delete `largest_rise.cc`, `rise_step.cc` and `step.hh` |
| `TRUST.md` | what each requirement rests on |

Delete `IMPROVEMENTS.md` too: it is about the example. On the way, `mil judge mil.json` tries only the proof, and
`mil native mil.json` only the C and C++. Then:

```bash
mil check mil.json                 # until it passes. It also tries the goal: the rule it names, its types, repeated questions.
                                   # It does not run the program: `mil bench` does
mil bench mil.json                 # right answers, and how fast for now
mil review mil.json                # writes SPEC_REVIEW.md: read it
mil freeze mil.json "your name"    # signs the rule and the goal
```
To change something you signed, see [GUIDE.md](GUIDE.md#6-change-something-or-upgrade).

## 1. The rule

Write it in the simplest way, however slow. The starter's rule compares every reading with every later one. The feed's rule
goes through all posts, selects, sorts and takes 20. Every faster version is compared with this one, so being easy to check
is worth more here than anything else.

## 2. The goal

`goal.json` says what "best" means. The starter's:

```json
{
  "goal": "Find the largest rise in each series with as little processor time as possible",
  "measure": {"name": "cpu_ns_per_reading", "better": "lower"},
  "limits": [{"name": "peak_memory_mb", "max": 64}],
  "workload": "goal/workload.py",
  "answers": {"matches": "MyProg.Spec.largestRise", "module": "MyProg.Spec.Model", "args": ["u32[]"], "returns": "u32"},
  "rounds": 40,
  "min_gain_percent": 3
}
```

The *workload* is a Python script that makes up questions, runs your program on them and measures it. `mil` asks the rule
for the right answers, and a program with a wrong answer gets no score. To write your own, start from the starter's script;
[the details are below](#the-workload-script).

The goal and the workload are part of what you sign, and `mil` insists that both are in `lock_files` in `mil.json`. Whoever
can change the goal can win without a better program.

**Think about these before you sign:**

- **Is the workload like real use?** The program will become good at exactly this.
- **Could a program win without being better?** It could keep old answers, do its work before the clock starts, or do it in
  another process. Close such ways in the workload, or set a limit for them. The first workload of `examples/feed` repeated
  64 requests, and a server that kept old responses looked ten times as good. Now no timed request comes twice, the time of
  every process the server has is counted, a server that starts one while it is timed is refused, and a limit covers the
  start.
- **Which costs must not grow?** Memory, start time, the slowest request. Each can be a limit.

`mil check` and `mil freeze` warn if the workload asks the same questions every time or repeats itself a lot. They cannot
tell whether it is like real use.

## 3. The design

Look for work that the rule does and the answer does not need. In the starter, only the lowest reading so far matters, so
one pass is enough:

```lean
def step (seen : Nat × Nat) (r : Nat) : Nat × Nat := (min seen.1 r, max seen.2 (r - seen.1))
```
`seen` is a pair: the lowest reading so far, and the largest rise so far. In the feed, only the newest 20 posts of each
followed author can appear, so the rest need not be read.

The design goes in `impl/MyProgImpl/Core.lean`, and the proof that it equals the rule in `Proofs.lean`. `mil judge mil.json`
checks the proof. If the shortcut is wrong for even one input, there is no proof to find.

**When a shortcut depends on the data, make the check part of the design.** The feed's shortcut is right only if posts were
stored in the order of their times. Nothing promises that, so the design looks first, and uses the plain rule when the
order is wrong. Leaving that check out was tried (idea 3 in the log) and rejected with a wrong answer.

## 4. The fast parts

Put the C or C++ in `native/`, and list each function that computes an answer in `native/native.json`:

```json
{"parts": [{"name": "largest_rise", "matches": "MyProg.Spec.largestRise", "module": "MyProg.Spec.Model",
            "sources": ["largest_rise.cc", "step.hh"], "args": ["u32[]"], "returns": "u32", "cases": "cases.py"}]}
```
This says: the C function `largest_rise` must give the answers of the definition `MyProg.Spec.largestRise`. An array becomes
a pointer and a length:

```c
uint32_t largest_rise(const uint32_t *readings, size_t n);
```
`mil native` writes the exact prototypes to `native/mil_native.h`. Include that file, and don't edit it: `mil audit` refuses
one that does not fit `native.json`. Every other field is in the
[reference](#fields-of-nativejson). Other languages, such as Rust, are not supported yet.

Keep whatever is not in such a function thin, such as reading input and printing. **Only the workload tries that code.** It
runs once with memory checks, but no bugs are planted there, and an error that the workload's input does not bring out
passes the audit. So put the input you fear into the workload: very long lines, empty input, the largest numbers. Be
wary of a speedup that comes from another way to read the input.

### What `mil native` does
1. **It compares.** It runs the function on 20,000 inputs, most of them random (up to half come from your `cases.py`, if you have one), and compares each result with Lean's. A few arrays have
   5,000, 20,000 and 70,000 elements, because a counter that is too small or a fixed buffer goes wrong only there. A function that takes a number beside
   the array, such as a window, also gets numbers near the length of these arrays.
2. **It compares again with memory checks,** which stop at errors such as reading past the end of an array. Memory that
   nothing was written to holds other values this time, so a function that reads it gives a wrong answer, if one of the
   inputs makes it matter.
3. **It plants bugs** in your code, one at a time, and counts how many of them the comparison notices. This tests the
   test. At least 70% must be noticed, unless you set another minimum.

The result for the starter, shortened:
```
  tested    largest_rise against MyProg.Spec.largestRise: 20,011 inputs, and 10 longer ones, up to
            1,000,016 elements
            planted bugs noticed  ██████████████████░░  12 of 13
            not noticed: step.hh:6: `<` to `<=`
```
**Look at each bug that was not noticed.** This one changes nothing: if a reading equals the lowest one, storing it again
makes no difference. If a bug does change answers, the inputs never reached that code. Add inputs that do to `cases.py`.

**This is a test, not a proof.** An error on an input that nobody tried stays hidden. The function is never called from two
threads at once.

### Tie the C++ to the design
With the fields above, the C++ is compared with the rule only. That leaves two gaps: the rule may be too slow to answer
long inputs, and C++ that takes another way to the same answers passes, although the proof says nothing about that way. Two
more fields close most of that. The starter uses both:

```json
{"parts": [{"name": "largest_rise", "matches": "MyProg.Spec.largestRise", "module": "MyProg.Spec.Model",
            "design": "MyProg.Spec.Impl.largestRise",
            "sources": ["largest_rise.cc", "step.hh"], "args": ["u32[]"], "returns": "u32", "cases": "cases.py"},
           {"name": "rise_step", "matches": "MyProgImpl.step", "module": "MyProgImpl.Core", "step_of": "largest_rise",
            "sources": ["rise_step.cc", "step.hh"], "args": ["u32", "u32", "u32"], "returns": "u32[]", "capacity": [0, 2]}]}
```

**`design`: let the proven design answer the long inputs.** It names the hole that your design fills. `mil` first checks
that rule and design agree on the usual inputs. Then the design answers longer ones, up to a million elements. The starter's
rule is too slow for 70,000 readings; its design answers a million in less than a second.

**`step_of`: compare one step of the design with the same step in C++.** Here `rise_step` must match `MyProgImpl.step`. The
code of the step goes in a header that both parts share:

```cpp
// step.hh: the step itself
static inline void step(uint32_t &lowest, uint32_t &best, uint32_t r) {
  if (r < lowest) lowest = r;
  else if (r - lowest > best) best = r - lowest;
}
```
```cpp
// largest_rise.cc: the whole function uses it
for (size_t i = 1; i < n; i++) step(lowest, best, readings[i]);
```
```cpp
// rise_step.cc: the step in a form that mil can call. Only for the test
size_t rise_step(uint32_t lowest, uint32_t best, uint32_t r, uint32_t *seen, size_t) {
  step(lowest, best, r);
  seen[0] = lowest;
  seen[1] = best;
  return 2;
}
```

`mil` tests the step like any other part. Then it checks that the whole function really uses it: on every line that both
share, a planted bug that breaks the step must break the whole function too. Otherwise `mil native` fails. The verdict
names those lines, and says how many of the noticed bugs are in shared code.

Three rules keep you out of trouble:

- Put the step in a header of its own, with one statement on a line.
- Let the function that `mil` calls only call the step. Code written there a second time is tested, but it is not what the
  program runs.
- A step must be right for every input, not only for those the program gives it.

Steps that add, divide or work on structures need more care: see [Steps in detail](#steps-in-detail).

**What this does not show.** `mil` sees that the design mentions the step, not that its result matters there. The whole
function could use the step only for some inputs and do something else for the rest. Whether the finished program calls the
tested function shows only in the answers to the workload.

Without these fields the full output says `not tied to a design` or `no step of the design matched`.

## 5. Improve

```bash
mil improve mil.json "The plain program"            # the first time: this is the version to beat
# change one thing in native/, then
mil improve mil.json "Read in blocks"
```
This checks the proofs, tests the C and C++, and then measures old and new in turn on the same new inputs, many times. A
change that wins is measured a second time, to rule out luck. The verdict goes into `IMPROVEMENTS.md`:

| Verdict | Meaning |
|---|---|
| start | the first version, and the one to beat |
| kept | right, within the limits, and better in two separate series of measurements |
| small gain | really better, but by less than `min_gain_percent` |
| inconclusive | the noise was larger than the gain, or the second series did not confirm it |
| dead end | no difference that could be measured, or worse |
| rejected | wrong answers, or over a limit |
| correction | a repair: right, and the version to beat from now on, whatever its speed |

The exit code is 0 for start, kept and correction, and 1 for everything else.

**Read `IMPROVEMENTS.md` before you try something,** so that no idea is tried twice. Change one thing at a time, and don't
measure the same version again in the hope of a better verdict.

| To | Do this |
|---|---|
| put the best version back | `mil improve --restore mil.json`. Your tests and notes stay. All of `native/` is saved in `.mil/before-restore/` first |
| find a version you tried | look in `.mil/versions/`, under the name in the last column of the log |
| only measure | `mil bench mil.json`. It logs nothing, and does not run `mil native` |
| repair an error in the best version | `mil improve --correct mil.json "<what was wrong>"`. A repair need not be faster |

Commit your work after each version that is kept. `.mil/` is not in git, so in a fresh clone `mil` knows the best version
only if the files in `native/` are that version.

**About the numbers.** `100 to 60: -40.0%` means that the measure fell by 40%. It holds for one machine and one workload.
Close other programs while you measure. The log also gives a range that contains the true change in 99 of 100 cases, if the
rounds behave like independent samples. When that range includes zero, there is no clear difference.

**To ship,** run `mil audit --lock <id> mil.json`. It builds the program from the audited files, checks its answers and
limits again, and leaves it in `.lake/audited/`. Ship that one.

## Reference

You can use the starter without this section. It holds the details, and the rules that `mil` enforces.

### Types
Numbers are `u8`, `u16`, `u32`, `u64` and `i64`, and truth values are `bool`. An array of any of them has `[]` after it, as
in `u32[]`. In Lean the definition may use `Nat`, `Int`, `Bool`, the fixed-size numbers, and lists or arrays of these. A
pair is two arguments, and as a result an array of two; `(a, b, c)` is three. A result with a list inside a pair is not
supported.

### Fields of `goal.json`

| Field | Meaning |
|---|---|
| `goal` | the goal in words |
| `measure` | `name`, as the workload reports it, and `better`: `lower` or `higher` |
| `limits` | optional. Each has a `name`, and a `max`, a `min` or both |
| `workload` | the script |
| `answers` | the rule that gives the right answers: `matches`, `module`, `args`, `returns`. It must be in a signed file, and every question and answer must have the [types](#types) named here |
| `rounds` | how often old and new are compared: 5 to 60, or 12 if left out |
| `min_gain_percent` | the smallest gain that is kept: 0.1 to 50, or 2 if left out |
| `machine` | optional: the processor the goal was signed for. `mil` warns on another one |

### The workload script
It has two commands, and runs in a sandbox without a network.

- `inputs <seed>` prints the questions of one round, one on each line: the arguments in order, with one space between them,
  and an array as `[3,1,4]` without spaces. For a rule that takes an array and a number, that is `[3,1,4] 2`. Use the seed,
  so that every round has new questions.
- `run <program> <inputs> <answers>` runs the program, compares every answer, and prints `{"wrong": 0, "measures": {…}}`,
  with the measure and every limit in `measures`. The answers arrive in the same form as the questions, one on each line. If
  something is wrong, a field `why` can say what.

**`<inputs>` and `<answers>` can each be read only once. Read all of both before you start the program.** Otherwise the
program could look the answers up, or work them out before the clock starts.

The right answers must not all be the same, because then a wrong program could not be told from a right one.

### Fields of `native.json`

| Field | Meaning |
|---|---|
| `name` | the C function |
| `matches`, `module` | the Lean definition it must match, and the module that definition is in. It must be in a signed file, except for a step |
| `sources` | the files it is built from, directly in `native/`, with the headers they use. `program.json` must build them too, except for a step |
| `args`, `returns` | the [types](#types). A function needs at least one argument |
| `capacity` | needed when the result is an array: how much room it gets. See below |
| `cases` | a Python file with a function of the same name as the part. It takes a random generator and returns one list of arguments |
| `design`, `step_of` | see [Tie the C++ to the design](#tie-the-c-to-the-design) |
| `when` | a condition, for a function that is right only for some inputs. Only inputs that meet it count, and the verdict says so. It must be a definition in a signed file, and enough of the inputs must meet it: a tenth of `runs`, and at least 500 |
| `runs` | how many random inputs: 1,000 to 1,000,000, or 20,000 if left out |
| `min_score` | the share of planted bugs that must be noticed: 0.5 to 1, or 0.7 if left out |
| `flags` | compiler flags, only in an app without a `program.json` |

**Results that are arrays.** The function writes to memory it is given, and returns how many elements it wrote:
```c
size_t rise_step(uint32_t lowest, uint32_t best, uint32_t r, uint32_t *out, size_t capacity);
```
`"capacity": [0, 20]` gives it 0 elements for each element passed in, plus 20. For one result for each element, write
`[1, 0]`.

**Bugs that can be planted.** `mil` changes operators, numbers and some words, but never `++` or `--`: write `count += 1`. If
fewer than five bugs fit in a function, `mil` says so, and you should read it yourself. If none fits, the test fails.

`native.json` is not signed. The verdict says which definition each part was compared with: read it.

### Fields of `program.json`

| Field | Meaning |
|---|---|
| `name` | the program: letters, digits and `_` |
| `sources` | the `.c`, `.cc`, `.cpp` or `.cxx` files, directly in `native/` |
| `flags` | compiler flags, or `-O2` if left out. The parts are tested with the same ones. Allowed are `-O0` to `-O3`, `-Os`, `-std=…`, `-m…`, `-D…`, `-funroll-loops`, `-ffast-math` and `-fno-…` |
| `libs` | libraries to link, by name |

### Long inputs
- If the rule cannot answer a size within 20 seconds, `mil` says so and tries none that are longer, unless a `design`
  answers them.
- A design can be slow in Lean too, as the one in `examples/feed` is. `mil` then says from which length on it was not used.
  If it needs more than two minutes for the usual inputs, the test fails.
- The C++ gets one minute for all the inputs that only the design could answer.

### Steps in detail
- **No condition.** A step cannot have a `when`. Nobody signed that condition, and it could hide a mistake.
- **Not the whole design.** `matches` must be a function that the design uses, not the design itself or the rule.
- **Numbers in Lean have no upper end; those in C++ do.** This matters when a step adds. For `count + 1`, use `uint64_t` in
  the C++ step, let the function that `mil` calls take `u32`, and return `u64[]`. Then no input that is tried can run over.
- **Checks for what never happens.** If a step needs one, such as for a division by zero, make it in the function that
  `mil` calls. In the step itself, no input of the program could reach it, and `mil` would say that the step is not used.
- **Structures.** If your design works on one, write the step on numbers and prove that it gives the same, as `merge_ids`
  does in `examples/feed`.
- `program.json` need not list the file of the function that `mil` calls.

### How `mil improve` treats special cases
- **A limit missed once** is tried again on the same inputs, because the machine may have been busy. A new version is
  rejected when it misses a limit twice. The best version so far counts as failed only after three failures. Wrong answers
  count at once.
- **The rule or the goal changed,** and the best version no longer meets it: the next version that does becomes the new
  start.
- **A change that does not compile** is not logged, because that says nothing about the idea.
- **Nothing changed in `native/`** since the best version: there is nothing to compare, and nothing is logged. New tests and
  notes don't count as a change.
