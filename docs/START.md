# Your first run

In about 15 minutes after the installation, you will test and time a small C++ program, make it several times faster with
one line, break it on purpose, and see the mistake rejected. You need no AI agent and no knowledge of Lean for this.

Lean is a programming language that can also check mathematical proofs. MakeItLean uses it to write down what the right
answer is.

## 1. Install

On Ubuntu, or on Windows in WSL with Ubuntu:

```bash
curl -sSfL https://raw.githubusercontent.com/leanprover/elan/master/elan-init.sh | sh -s -- -y --default-toolchain none
. ~/.elan/env
sudo apt-get install -y bubblewrap python3 git g++
git clone https://github.com/iliketocode2/MakeItLean.git ~/MakeItLean
cd ~/MakeItLean/cli && lake build
export PATH="$HOME/MakeItLean/cli/.lake/build/bin:$PATH"
```

The first line installs `elan`, which fetches the right version of Lean when it is needed. `bubblewrap` is the sandbox in
which `mil` runs code that it does not trust. `lake build` builds `mil`, the command-line tool. The `export` line lasts until
you close the terminal; add it to your shell's startup file to keep it.

On macOS, or if you don't want to change your system, use the [container](GUIDE.md#1-install). It has been tested on
Linux only.

Now check the machine:

```bash
mil doctor
```

Each line says `PASS`, `WARN` or `FAIL`, with a fix where one is needed. The last line should be `doctor: ready`. A warning
about `node` does not matter here.

On Ubuntu 24.04 the line `bubblewrap sandbox` may fail. The fix that `mil` prints there,
`sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0`, changes a security setting for the whole system. If you
would rather not do that, use the container.

## 2. Create the example

```bash
cd ~ && mil init --fast MyProg myprog && cd myprog
```

`MyProg` is the program's name, and `myprog` the new folder.

This makes a folder with a complete small program. It reads series of numbers, such as water levels, and prints for each
series the largest rise from one reading to a later one. For `5 2 4 9 1 6` the answer is 7, from 2 to 9.

These are the files to know:

| File | What it holds |
|---|---|
| `REQUIREMENTS.md` | what the program must do, in plain English |
| `MyProg/Spec/Model.lean` | **the rule:** the right answer, computed in the simplest way. It compares every reading with every later one |
| `goal.json`, `goal/workload.py` | **the goal:** what is measured, and on which input |
| `impl/` | **the design:** a faster way in Lean, with the proof that it gives the same answers |
| `native/` | **the program** in C++, which follows the design |

For a program that an AI agent will write, add `--agent claude` or `--agent codex`: that also writes instructions for the
agent. You need neither for this page.

## 3. Test it and time it

```bash
mil improve mil.json "The plain program"
```

The text in quotes is a name for this version. On one laptop this took 3 to 5 minutes, depending on what else was running.
At the end you see a box that says `START`: this is the version to beat.

## 4. Make it faster

The program reads its input slowly, because C++ keeps its streams in step with those of C. This line turns that off:

```bash
sed -i '/^int main()/a\  std::ios::sync_with_stdio(false);' native/main.cc
mil improve mil.json "Read in blocks"
```

This takes 4 to 6 minutes, because old and new are now timed against each other, in two separate series. The end looks like this:

![The end of the run: every step passes, the processor time per reading falls from 219.8 to 39.34 nanoseconds, which is -82.1%, and the verdict is "KEPT idea 2".](images/improve.svg)

*The lines about the second tested function are left out of this picture.*

Your times will differ. The change should be similar: it was 82 to 83% each time on that laptop.

## 5. Break it on purpose

Turn one comparison around, so that the program remembers the highest reading and not the lowest:

```bash
sed -i 's/if (r < lowest)/if (r > lowest)/' native/step.hh
mil improve mil.json "Broken on purpose"
```

In less than two minutes you see a red cross at "The C++ matches the rule (tested)", and a verdict like this:

```
  ╭───────────────────────────────────────────────────────────────────────────────────────────────╮
  │ REJECTED  idea 3 before measuring                                                             │
  │ largest_rise is not MyProg.Spec.largestRise (as it ships):                                    │
  ╰───────────────────────────────────────────────────────────────────────────────────────────────╯
      input:  [2795001448,3741965803,2289542995,283422307,3289183658,3447251333,1999300542,22891110,3180139599,206593205,3374473199,3444769125,181413028,1850526259]
      Lean:   3421878015
      largest_rise: answered 4000252826
```

`mil` found an input for which the program and the rule disagree. `Lean` is the right answer: the rise from 22891110 to
3444769125. The last line is what the broken program said. Your input will be another one, because the inputs are random.
The speed was never measured: a wrong answer ends the attempt.

Now put the best version back:

```bash
mil improve --restore mil.json
```

This restores the program in `native/` and leaves your tests and notes alone. The broken version is not lost: `mil`
prints the folder in which it saved it. All three ideas are in `IMPROVEMENTS.md`, with their
results, so that nobody tries the same thing twice.

## How to read the output

**The three words on the left** are three kinds of evidence:

- `proven`: the design in Lean gives the same answer as the rule, for every input.
- `tested`: the C++ gave the right answers on the inputs that were tried. It could still be wrong on another one.
- `measured`: a speed, on this machine and this workload. `mil audit` prints this word; `mil improve` shows the two bars.

**`planted bugs noticed 12 of 13`.** `mil` changes the C++ in small ways, one at a time, and checks whether the tests notice.
The more they notice, the more a passing test is worth.

**``not noticed: step.hh:6: `<` to `<=` ``.** This is the one that got away, and here it is harmless. The two versions differ
only when a reading equals the lowest so far, and then both give the same answer. In your own program, look at each
one: if it could change an answer, your tests have a gap.

**`99% interval of the change`.** If the rounds behave like independent samples, the true change lies in this range in 99 of
100 cases. If the range includes zero, `mil` does not call the change a gain.

**Times that differ between two series.** The plain program has measured 94 nanoseconds in one series and 202.5 in the
next, on the same laptop. A laptop can be twice as fast in one second as in the next. Old and new run in turn, so both are
affected alike, and the percentage stays about the same. Compare percentages, not times.

**`WARNING: the goal is not signed off`.** Nobody has approved the rule and the goal yet, so an agent could still
change them to make the result look better. For the example that is fine. For your own program you sign them with
`mil freeze`.

**`NOTE: … is too slow, or too deep, for arrays of 70000 elements`.** The simple rule cannot answer very long inputs in a
reasonable time. The proven design answers them instead, and the C++ is compared with that.

**`Full output`.** The last line names a file with everything that `mil` and its tools printed. When a script or an agent
runs `mil`, it gets the full output directly.

`mil improve` ends with exit code 0 when the version is kept, and with 1 when it is not.

## Next: a rule of your own

Start with a small function that has a clear right answer, and make a new folder for it with `mil init --fast --agent claude` (or `--agent codex`).

- **With an AI agent:** start it in the new folder, and describe in a paragraph what the function must do. Its
  instructions tell it to write `REQUIREMENTS.md` first and to wait for your approval. The [guide](GUIDE.md) says what to
  check before you approve.
- **By hand:** possible if you can write proofs in Lean. Write `REQUIREMENTS.md`, with a few examples that you worked out
  yourself, then the rule in `Spec/Model.lean`, as simply as you can. The design also needs a proof:
  `impl/MyProgImpl/Proofs.lean` is a short example, and [LEAN_IDIOMS.md](../knowledge/LEAN_IDIOMS.md) helps. If you don't
  know Lean, use an agent.

[Building the fastest program](OPTIMIZE.md) lists every file to change, in order. Before you rely on a result, read
[what the checks can miss](GUARANTEES.md#known-limits-read-these-before-relying-on-an-app). If something fails, see
[Troubleshooting](TROUBLESHOOTING.md).
