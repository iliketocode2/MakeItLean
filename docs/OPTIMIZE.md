# Building the fastest program that is still right

The idea comes from a server challenge ([RESEARCH.md](RESEARCH.md), section 3b). One entrant described the server in
Lean first, proved that a cheap way of reading the data gives the same answers as the slow one, and only then generated
the C. The proof is what made the shortcut safe to take. This guide does the same with `mil`, and
[`examples/feed`](../examples/feed) is the result: a small web server whose requests went from about 60 to 3.6
microseconds of processor time (on one laptop; clients send 16 requests at a time).

| Step | What you get | How sure is it? |
|---|---|---|
| 1. State the rule plainly | a definition in Lean that is easy to check by reading | you approve it |
| 2. State the goal | what "best" means, on which workload, within which limits | you approve it |
| 3. Design in Lean | a fast plan with a proof that it equals the plain rule | proven |
| 4. Write the fast parts | C or C++ that follows the plan, step by step | tested against Lean |
| 5. Improve | each idea is tested, measured, then kept or dropped | measured |

Lean cannot prove how long something takes on a real processor. It proves that a shortcut changes no answer; a stopwatch
does the rest.

## Start from a working example
```bash
mil init --fast MyProg myprog && cd myprog
mil improve mil.json "The plain program"        # test it, measure it: the version to beat
```
You get a small program that finds the largest rise in a series of readings, with all five steps in place. Its input is read
slowly. Add `std::ios::sync_with_stdio(false);` as the first line of `main()` in `native/main.cc`, and run
`mil improve mil.json "Read in blocks"`: on one laptop, the cost per reading fell by about 85%. Then break
`native/step.hh` on purpose and see it rejected.

On a terminal you see the steps, the graphics and the verdict. The last line names the file with the full output, and
`mil --verbose improve …` shows all of it at once. The exit code is 0 when the version is
kept, and 1 when it is not.

To put your own rule in its place, change these files in this order. Your agent can do it; you approve the first three.
On the way, `mil judge mil.json` tries only the proof, and `mil native mil.json` only the C++.

| File | What to write |
|---|---|
| `REQUIREMENTS.md` | what the program must do, with worked examples |
| `MyProg/Spec/Model.lean` | the rule, in the simplest way |
| `goal.json`, `goal/workload.py` | what "best" means and the use it is measured on. `answers` in `goal.json` names your rule and its types |
| `MyProg/Spec/Contract.lean` | the hole (your design) and the obligation (it equals the rule) |
| `MyProg/Spec/Properties.lean`, `MyProg/SpecCritic/` | the worked examples as `#guard` lines, facts that show that the rule says what you mean, wrong designs |
| `impl/MyProgImpl/`, `impl/fill.json` | the design, its proof, and which name fills which hole. Import `MyProg.Spec.Model`, not `MyProg.Spec`, which has the open hole in it |
| `mil.json` | `holes` and `obligations`: the new names |
| `native/` | the C or C++. `native.json` lists the functions, `program.json` the sources, `cases.py` special inputs. Delete `largest_rise.cc`, `rise_step.cc` and `step.hh` |
| `TRUST.md` | what each requirement rests on |

After the change, delete `IMPROVEMENTS.md`: it is about the example. Then:
```bash
mil check mil.json                 # until it passes. It also tries the goal: the rule it names, its types, repeated questions
mil bench mil.json                 # right answers, and how fast for now
mil review mil.json                # writes SPEC_REVIEW.md: read it
mil freeze mil.json "your name"    # signs the rule and the goal
```
To change something you signed, move `spec.lock` away (to `spec.lock.old`, say) and do the last two steps again.

The sections below explain each step, with the larger example.

## 1. The rule
Write it in the simplest way, however slow. The feed in `Feed/Spec/Model.lean` goes through all posts, selects, sorts and
takes 20. Every faster version is compared with this one, so clarity is worth more here than anything else.

## 2. The goal
`goal.json` belongs to the spec. List it and the workload in `lock_files` in `mil.json`, so that they are part of what you
sign: whoever can change the goal can win without a better program.

```json
{
  "goal": "Answer feed requests with as little processor time as possible",
  "measure": {"name": "cpu_us_per_request", "better": "lower"},
  "limits": [{"name": "peak_memory_mb", "max": 64}, {"name": "start_ms", "max": 500}],
  "workload": "goal/workload.py",
  "answers": {"matches": "Feed.Spec.answers", "module": "Feed.Spec.Model",
              "args": ["u32[]", "u32[]", "u32[]", "u32[]", "u32[]", "u32[]"], "returns": "u32[]"},
  "rounds": 10,
  "min_gain_percent": 3
}
```

The workload is a script with two commands. `inputs <seed>` prints the questions of one round. `mil` asks the Lean
definition for the right answers and passes them to `run <program> <inputs> <answers>`, which runs the program, compares
every answer, and prints `{"wrong": 0, "measures": {…}}`. A program with a wrong answer gets no score. `<answers>` can be
read only once, so that the program cannot look there: read all of it before you start the program.

`inputs` prints one question on each line: the arguments in order, with one space between them, and an array as `[3,1,4]`
without spaces. For a rule that takes an array and a number, that is `[3,1,4] 2`. The answers arrive in the same form, one
on each line. The types are `u8` to `u64`, `i64` and `bool`, and arrays of them, such as `u32[]`.

`<inputs>` can be read only once, too: a program that sees the questions early could work out the answers before the
clock starts.

Think about these before you sign:
- **Is the workload like real use?** The program will become good at exactly this.
- **Could a program win without being better?** By keeping old answers, by doing its work before the clock starts, or in
  another process. Close such ways in the workload, or name a limit for them. The example's first workload repeated 64
  requests, and a server that kept old responses looked ten times as good. Now no timed request comes twice, the time of
  every process the server has is counted, a server that starts one while it is timed is refused, and a limit covers the start.
- **Which costs must not grow?** Memory, start time, the slowest request. Each can be a limit.

## 3. The design
Look for work that the rule does and the answer does not need. A proof tells you whether you are right. In the example:
only the newest 20 posts of each followed author can appear in a feed, so the rest need not be read. `FeedImpl.feed` is
that plan, and `mil judge` checks the proof that it equals the rule.

**When a shortcut depends on the data,** make the check part of the design. This one is right only if posts were stored
in the order of their times. The obligation has no such condition, so the design has to look, and use the plain rule when
the order is wrong. A design that forgets this has no proof.

## 4. The fast parts
Put the C or C++ in `native/`. In `native/native.json`, name for each function the definition of the frozen spec that it
must match:

```json
{"parts": [{"name": "feed_once", "matches": "Feed.Spec.feed", "module": "Feed.Spec.Model",
            "sources": ["feed.cc", "feed.hh"], "args": ["u32[]", "u32[]", "u32[]", "u32"], "returns": "u32[]",
            "capacity": [0, 20], "cases": "cases.py"}]}
```

A C function gets an array as a pointer and a length. If its result is an array, it writes that to memory it is given and
returns how many elements it wrote:

```c
size_t feed_once(const uint32_t *authors, size_t n_authors, const uint32_t *times, size_t n_times,
                 const uint32_t *follows, size_t n_follows, uint32_t before, uint32_t *out, size_t capacity);
```

`capacity` in `native.json` says how much room it gets: `[0, 20]` is 0 for each element passed, plus 20. For one result
for each element, write `[1, 0]`. `mil native` writes the exact prototype to `native/mil_native.h`.

`mil native mil.json` then
1. runs the function on thousands of random inputs and compares each result with Lean's. A few arrays have 5,000, 20,000
   and 70,000 elements, because a counter that is too small or a fixed buffer goes wrong only there. If the definition is
   too slow for them, `mil` says so. Only a proven design can then answer such inputs (see below);
2. does it again with checks for memory errors and undefined behavior, and with other values in memory that nothing was
   written to. A function that reads such memory gives a wrong answer then, if one of the inputs makes it matter;
3. plants bugs in the code, one at a time, and counts how many of them the comparison notices.

Look at the bugs that were not noticed. Often they change only the speed. If one changes answers, add inputs that reach
it to `cases.py`. A function can be so small that fewer than five bugs fit in it; `mil` then says so, and you should read
it yourself. A condition on the inputs (`when`) must be a definition of the frozen spec. The fields are explained at the top of `tools/native.py`. Rust and other languages are not supported yet.

**This is a test, not a proof.** An error on an input that nobody tried stays hidden. The verdict says so, with the length
of the longest array: `tested, not proven: feed_once is Feed.Spec.feed`. The function is
never called from two threads at once.

### Tie the C++ to the design
So far the C++ is compared with the rule only. C++ that takes another way to the same answers passes, and so does C++ that
goes wrong on inputs too long for a slow rule. Two more fields in `native.json` change that:

```json
{"parts": [{"name": "largest_rise", "matches": "MyProg.Spec.largestRise", "module": "MyProg.Spec.Model",
            "design": "MyProg.Spec.Impl.largestRise",
            "sources": ["largest_rise.cc", "step.hh"], "args": ["u32[]"], "returns": "u32"},
           {"name": "rise_step", "matches": "MyProgImpl.step", "module": "MyProgImpl.Core", "step_of": "largest_rise",
            "sources": ["rise_step.cc", "step.hh"], "args": ["u32", "u32", "u32"], "returns": "u32[]", "capacity": [0, 2]}]}
```

- **`design`** names the hole of the contract that your design fills. `mil` checks that rule and design agree on the usual
  inputs. Then the design answers longer ones, up to a million elements, and the C++ has a minute for all of them. In the
  starter the rule is too slow for 70,000 readings, and the design answers a million in less than a second. A design can
  also be slow in Lean, as the one in `examples/feed` is. `mil` then says from which length on it was not used.
- **`step_of`** makes a part one step of that design. `matches` is a function that the design uses. `mil` compares the two
  like any other part. Then it plants the bugs that this test noticed in the whole part. On every line that both share, one
  of them must make the whole part wrong as well. Otherwise the whole part does not use the step, or not all of it, and
  `mil native` fails. The verdict names the lines, and says how many of the noticed bugs are in shared code. The whole
  design, or the rule itself, is not accepted as a step.

Put the step in a header that both parts have in their `sources`. The function that `mil` calls goes in a file of its
own, which `program.json` need not list. That function should only call the step: code that is written there a second
time is tested, but it is not what the program runs. In the header, put one statement on a line, because `mil` asks
for one bug per line. A step takes and gives numbers, truth values, pairs and lists. A result with a list in a pair is
not supported. A pair is two arguments, and as a result an array of two; `(a, b, c)` is three. If your design works on
a structure, write the step on numbers and prove that it gives the same, as `merge_ids` does in `examples/feed`. A
step must be right for every input, not only for those that the program gives it: a condition that nobody signed could
hide a mistake. This matters when a step adds, because numbers in Lean have no upper end. For `count + 1`, use
`uint64_t` in the C++ step, let the function that `mil` calls take `u32`, and return `u64[]`: then no input that is
tried can run over. If a step needs a check for something that never happens in the program, such as a division by
zero, make that check in the function that `mil` calls. In the step, no input of the program could reach it, and `mil`
would say that the step is not used.

The verdict lists each step as tested, not proven. For a part without these fields it says `not tied to a design` or
`no step of the design matched`. What this shows has limits. `mil` sees that the design mentions the step, not that
its result matters there. The whole part could use the step only for some inputs and do something else for the rest.
And whether the finished program calls the tested function shows only in the answers to the workload.

`native/program.json` says how the whole program is built: its name, sources, flags and libraries.

## 5. Improve
```bash
mil improve mil.json "The plain server"            # the first time: this is the version to beat
# change something in native/, then
mil improve mil.json "Send all responses together"
```
This checks the proofs, runs `mil native`, and measures old and new in turn on the same new inputs, many times. The verdict
goes into `IMPROVEMENTS.md`:

| Verdict | Meaning |
|---|---|
| kept | right, within the limits, and better in two separate series of measurements |
| small gain | really better, but by less than `min_gain_percent` |
| inconclusive | the noise was larger than the gain. The row says how large a gain would have shown |
| dead end | no difference that could be measured, or worse |
| rejected | wrong answers, or over a limit |
| correction | a repair: right, and the version to beat from now on, whatever its speed |

Read that file before you try something, so that no idea is tried twice. `mil improve --restore mil.json` puts the best
version of the program back. It leaves your tests and notes alone, and first saves all of `native/` in
`.mil/before-restore/`. Every version that was tried stays in `.mil/versions/`. `mil bench mil.json` only measures: it logs
nothing, and it does not run `mil native`.

One bad run of the best version, such as a limit missed on a busy machine, is tried again. Only wrong answers, or three
failures on the same inputs, count against it.

If you find an error in the best version, repair it and run `mil improve --correct mil.json "<what was wrong>"`: a repair
need not be faster. If the goal or the spec changed and the best version no longer meets it, the next version that does
becomes the new start. A change that does not compile is not logged, because that says nothing about the idea.

**About the numbers.** `100 to 60: -40.0%` means that the measure fell by 40%. They hold for one machine and one workload. Close other programs while you measure. `mil` gives a
range that contains the true change in 99 of 100 cases, if the rounds behave like independent samples. When that range
includes zero, it says that there is no clear difference.

`mil audit` builds the program from the audited files, checks its answers and limits again, and leaves it in
`.lake/audited/`. That is the one to ship.
