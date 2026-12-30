# MakeItLean

MakeItLean helps an AI coding agent make a small program faster and checks that its answers stay right: you approve the
correct answer in its simplest form, and every faster version is checked against that and timed.

![A recorded run of "mil improve" in a terminal. Eleven steps pass, among them "The design is proven equal to the rule" and "The C++ matches the rule (tested)". Two bars show the processor time per reading in nanoseconds, 219.8 before and 39.34 after, a change of -82.1%. The verdict reads "KEPT idea 2".](docs/images/improve.svg)

*A real run on one laptop, with the example that `mil init --fast` creates. The change is one line of C++. The lines
about a helper function are left out here.*

**Status: a research prototype.** So far it has been used on its own examples only, on Linux and WSL.

## How it works

1. **You approve the rule.** It says what the right answer is, in the simplest way, however slow. It is written in
   [Lean](https://lean-lang.org), a programming language that can also check mathematical proofs.
2. **You approve the goal.** It names what to measure, on which workload, and within which limits.
3. **A faster design is proven.** It is written in Lean too, with a proof that it gives the rule's answer for every input.
4. **The C or C++ is tested.** `mil`, the command-line tool, compares it with the rule and the design on thousands of
   inputs. It also plants bugs in the code, to see whether those tests would notice them.
5. **Each idea is measured.** Old and new run in turn. A change stays only if its answers are still right and it is
   measurably faster.

```mermaid
flowchart LR
    rule["The rule<br/>simple and slow, in Lean"]
    design["The design<br/>fast, in Lean"]
    code["The program<br/>C or C++"]
    better{"Right, and<br/>measurably faster?"}
    kept["Kept: the version to beat"]
    logged["Not kept, but logged"]
    design -->|"proven equal to"| rule
    code -->|"tested against"| rule
    code -->|"tested against"| design
    code --> better
    better -->|yes| kept
    better -->|no| logged
```

An AI coding agent, such as Claude Code or Codex, usually writes the Lean and the C++. The ideas come from the agent or
from you. `mil` finds none itself: it tells you whether an idea is still right and whether it helps.
The example below needs no Lean. For a program of your own, you or your agent must be able to write a proof in Lean.

## Is it for you?

| Good fit | Poor fit |
|---|---|
| A small function with a clear right answer, whose speed or correctness matters | A user interface or a whole web application |
| Parsing, merging, search, ranking, calculations, permission rules | Code that mostly waits for a database or a network |
| Someone will read a short rule in Lean, with an English sentence beside each definition | Nobody will read the rule, so nobody knows whether it says what you mean |
| An attempt may take a few minutes | You need an answer in seconds |

## Quick start

You need Linux or WSL. For macOS, or to leave your system as it is, there is a
[container](docs/GUIDE.md#1-install), so far tested on Linux only.

**Install** (Ubuntu):

```bash
# Lean's version manager; each project then fetches the Lean version it names
curl -sSfL https://raw.githubusercontent.com/leanprover/elan/master/elan-init.sh | sh -s -- -y --default-toolchain none
. ~/.elan/env
sudo apt-get install -y bubblewrap python3 git g++

git clone https://github.com/iliketocode2/MakeItLean.git ~/MakeItLean
cd ~/MakeItLean/cli && lake build                # builds `mil`
export PATH="$HOME/MakeItLean/cli/.lake/build/bin:$PATH"   # add it to ~/.bashrc to keep it
mil doctor                                       # checks all of this, and prints a fix for what is missing
```

**Try the example,** a small program that finds the largest rise in a series of readings. This needs no AI agent:

```bash
cd ~ && mil init --fast MyProg myprog && cd myprog   # the program's name, then the new folder
mil improve mil.json "The plain program"         # took 3 to 5 minutes on one laptop
```

You should see a list of steps with check marks, then what was proven and what was tested, and a box that says `START`:
this is the version to beat.

**Next:** go on with [your first run](docs/START.md). You make the program faster with one line, break it on purpose, and
see the mistake rejected.

## What is proven, tested and measured

These are three different kinds of evidence, and `mil` reports them separately.

| | What it covers | What it does not cover |
|---|---|---|
| **Proven** | The design in Lean gives the same answer as the rule, for every input | Whether the rule says what you mean, and how fast anything is |
| **Tested, not proven** | The C or C++ gave the right answers on the inputs that were tried | An input that nobody tried |
| **Measured, not proven** | The speed on one machine and one workload | Other machines, other workloads, and whether something faster exists |

Each program has a file `TRUST.md` that says which requirement rests on what.

## Limits

- **You have to read the rule.** A proof shows that the design follows the rule, not that the rule is what you wanted.
- **The program becomes good at your workload.** Choose one that is like real use and hard to win by a trick.
- **The checks stop an agent that cuts corners, not a determined attacker.** Read the
  [known limits](docs/GUARANTEES.md#known-limits-read-these-before-relying-on-an-app) before you rely on a result.
- **The rule's own code runs outside the sandbox.** Read a rule that someone else wrote before you build it.
- **Fast parts are in C or C++.** Rust and other languages are not supported yet.

## A larger example

[examples/feed](examples/feed) is a small web server that returns the newest posts by the people a user follows. A proven
shortcut and two measured changes took it from about 60 to 3.6 microseconds of processor time per request.

That holds for one laptop (Intel Core Ultra 9 288V), a workload of 8,000 posts by 200 users, and 8 connections that send
16 requests at a time. A later change that only moved code was logged at 4.6; the two versions are equally fast, within the
noise. The [log of every idea](examples/feed/IMPROVEMENTS.md) also has one that was rejected for wrong answers, and one
whose gain was smaller than the noise.

## Read more

| To | Read |
|---|---|
| do a first run, step by step | [Your first run](docs/START.md) |
| make your own program fast | [Building the fastest program](docs/OPTIMIZE.md) |
| choose a template, and give the approvals that only you can give | [Guide for developers](docs/GUIDE.md) |
| call a proven function from another program, and check it in CI | [Integration](docs/INTEGRATION.md) |
| look up a command, a flag or an output file | [Commands](docs/COMMANDS.md) |
| know what an audit shows and what it does not | [Guarantees](docs/GUARANTEES.md) |
| fix a problem | [Troubleshooting](docs/TROUBLESHOOTING.md) |
| see what changed between versions | [Changelog](CHANGELOG.md) |

[All documents](docs/README.md) lists the rest, with the project's history. Coding agents start with
[agents/AGENTS.md](agents/AGENTS.md).

## License

MIT, see [LICENSE](LICENSE).
