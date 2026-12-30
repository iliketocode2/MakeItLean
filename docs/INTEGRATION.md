# Call the checked function from your application

`mil` checks a function. Your application needs something it can call. What that is depends on the template you started
from:

| You used | Your application calls | Go to |
|---|---|---|
| `mil init --pure` or `--lib` | the *bridge*: a small program that takes one JSON request on a line and answers with one line | [The shortest route](#the-shortest-route) |
| `mil init --fast` | the program itself, or its C function | [A fast program in C or C++](#a-fast-program-in-c-or-c) |
| `mil init` (keeps data on disk) | its `serve` command, one line in and one line out. The audit's self-test covers it, so no bridge is needed | the app's `REQUIREMENTS.md` |

## The shortest route

This uses the template's own example, `maxOf`, the larger of two numbers. Nothing has to be written or signed to try it.

```bash
mil init --pure --agent claude JobSplit rules/jobsplit
cd rules/jobsplit
mil check mil.json                          # proves the example, and writes a file that the bridge needs
cd bridge && lake build && python3 test.py  # builds the bridge and tests it
echo '{"fn": "maxOf", "a": 3, "b": 5, "id": 1}' | .lake/build/bin/jobSplit-bridge
```
```
{"id":1,"ok":5}
```

From Python, copy `bridge/client.py` into your application. It needs only the standard library.
```python
from client import Bridge

rules = Bridge("rules/jobsplit/bridge/.lake/build/bin/jobSplit-bridge", timeout=2.0)
print(rules.call("maxOf", a=3, b=5))    # 5
```

The test took two and a half minutes on a busy laptop.

That is all the plumbing. What is left is to put your own rule in, sign it, and ship the program that the audit built.

```
your application  --one JSON line-->  bridge program  -->  proven function
   (any language)  <--one JSON line--  (bridge/, tested)     (impl/, proven)
```

| Part | Where | How it is checked |
|---|---|---|
| The rule | `<App>/Spec/` | you approve it, and `mil freeze` locks it |
| The function | `impl/` | proven to meet the rule (`mil audit`) |
| The bridge | `bridge/` | tested against the rule, and reviewed by a person; **not proven** |
| Your application | your code | your own tests |

## 1. Choose the rule

[GUIDE.md](GUIDE.md#which-part-of-a-larger-system-fits) says which part of a larger system fits. For a posting board,
"may this user delete this comment?" is a good first rule. Dividing jobs between workers by their weights is another. A
good first rule:

- **Is a calculation.** Everything it needs is in the request: no database, clock or network. Your application looks up who
  wrote the comment and who is a moderator, and passes that on.
- **Uses whole numbers.** Send milliseconds, not seconds with a decimal point. The bridge refuses decimals.
- **Has exactly one right answer for each request.** "The shares add up to the number of jobs, and each is within one job of
  its exact value" has several, because any worker could get the leftover job. A later version of the code could move that
  job and still pass every check. Say who gets it, for example "round every share down, then give the leftover jobs to the
  first workers, one each".

Then follow [GUIDE.md](GUIDE.md#3-approve-the-requirements) from the requirements on.

## 2. Fit the bridge to your rule

The bridge that `mil init` makes works for the template's example. When your rule replaces it, three files change. Your
agent can do it; you review the result.

| File | What it holds |
|---|---|
| `Main.lean` | Lists each function with its fields, checks that the inputs are allowed, and calls the proven function by the rule's name (`Impl.splitJobs`). Keep all other logic out: nothing here is proven |
| `Check.lean` | The checker, for tests only. It judges answers by the signed rule and must not import the implementation |
| `cases.py` | Worked examples copied from `REQUIREMENTS.md`, wrong answers, requests to refuse, and a generator of random requests |

The example's name, `maxOf`, is also in `mil.json`, `impl/fill.json`, `REQUIREMENTS.md`, `TRUST.md`, and the files in
`<App>/Spec/`, `<App>/SpecCritic/` and `impl/<App>Impl/`. `mil` writes the file that says which code was proven for each
function, so run `mil check mil.json` before you build the bridge again.

`python3 test.py` sends 20,000 random requests to the bridge, and the checker judges every reply. It also leaves out and
mistypes every field of every example, and fails if a function has no examples.

**Finish `Check.lean` and `cases.py` before you sign.** They decide what counts as right, so they are in `lock_files`.

`mil audit` builds and tests the bridge again, from the audited files and with its own copy of the test. **Ship the program
it leaves in `.lake/audited/`**, here `jobSplit-bridge` (the app's name with a small first letter), not the one you built by
hand.

When you review the bridge, look for these:

- **The inputs are checked before every call.** The proof says nothing about inputs that the rule does not allow.
- **`Main.lean` and `Check.lean` read the same field names.** If both misread a field in the same way, only the worked
  examples notice, so use examples where swapping two inputs changes the answer.
- **`random_request` reaches the hard cases:** zero, equal values, empty lists, very large numbers, and lists longer than
  you expect. The test cannot see a mistake that only shows on values it never tries.

## 3. Call it from your application

In Python, with a function `splitJobs` of your own:
```python
from client import Bridge, NoAnswer, Refused

rules = Bridge("/opt/rules/jobSplit-bridge", timeout=2.0)

try:
    shares = rules.call("splitJobs", jobs=825, weights=[1000, 2500])
except Refused:    # the rule does not allow these inputs: a bug in the caller, or bad data
    ...
except NoAnswer:   # the program crashed, was busy or took too long: retry, or stop
    ...
```
Calls take turns, and `timeout` covers the wait. If many threads call at once, create several `Bridge` objects.

Four habits matter more than the code:

- **Decide what happens without an answer.** Often the best is to stop and report it. Falling back to an older, unproven
  calculation brings that calculation's bugs back without anyone noticing.
- **Recheck what is cheap to check**, such as `sum(shares) == 825`. It catches the wrong field being sent.
- **If you will need the same answer later, store it.** After the rule changes, computing it again gives another answer.
- **Convert at the edge.** Turn decimals into whole numbers of a smaller unit once, before the call, with a rounding rule
  you chose.

### In another language
The protocol is one JSON object per line each way. A client must:

1. put a new `id` in each request, and accept only an answer that repeats it. Send one request at a time;
2. stop the program after a timeout, a crash or an interrupted call, and start a new one. Otherwise the next call can read
   the previous call's answer;
3. start its own program in each process (web servers often fork their workers);
4. keep whole numbers exact. JavaScript's `JSON.parse` rounds numbers above 2^53;
5. send whole numbers, never a decimal point. The program refuses `10.5`, but `1e3` is a whole number to it.

An answer is `{"ok": …}` or, for a refused request, `{"error": "…"}`, each with the `id` you sent.

## A fast program in C or C++

An app from `mil init --fast` has no bridge. There are two ways to use it.

**Run the program.** `mil audit` leaves it in `.lake/audited/`. The starter reads one series on each line and prints one
answer for each:
```bash
printf '5 2 4 9 1 6\n8 6 3\n' | .lake/audited/myProg
```
```
7
0
```
This is the program that was tested and measured, so nothing new has to be trusted except your own reading and writing.

**Call the function.** The parts listed in `native/native.json` are plain C functions, and `mil` writes their prototypes to
`native/mil_native.h`. In a C or C++ application, add the part's sources to your build (`largest_rise.cc` and `step.hh` in
the starter) and call it:
```cpp
#include "mil_native.h"

uint32_t readings[] = {5, 2, 4, 9, 1, 6};
uint32_t rise = largest_rise(readings, 6);    // 7
```
Other languages can load the same function from a shared library that you build. Either way, keep in mind:

- **You are now building the code yourself.** `mil` tested it as compiled with `gcc` or `g++` and the flags in
  `native/program.json`. Use the same flags where you can, and test the function again inside your application.
- **The types have limits.** The starter takes numbers below 2^32. Check yours before you convert them.
- **`mil` never calls a function from two threads at once.** If you will, make sure it keeps no state between calls.
- **An array result needs room.** `capacity` in `native.json` says how much ([OPTIMIZE.md](OPTIMIZE.md#4-the-fast-parts)).

## 4. Check it on every change

Outside the MakeItLean checkout, `mil init` also writes `ci/mil-audit.yml`, a GitHub Actions workflow. On every push and
pull request it audits the app against your lock id, and keeps the audited programs as a download. Run `mil init` inside
your repository (after `git init`), so that the workflow knows where the app is; otherwise correct its `APP` line.

1. Copy it to `.github/workflows/mil-audit-<App>.yml` at the top of your repository.
2. Add the repository variable it names (`MIL_LOCK_<App>`), with the lock id that `mil freeze` printed.
3. Commit the `lake-manifest.json` files, and put `.lake/` in `.gitignore`: the workflow refuses committed build output.
4. Require the check before merging, and require a person's review of changes to `.github/`, the app's `Spec/` and
   `spec.lock`, and `bridge/`.

Without step 4 the check protects little. **An agent that can change the workflow without review can switch the check
off.** The lock id needs care too: **anyone who can push to the repository can change such a variable** (GitHub asks only
for write access). If an agent has a token with that access, compare the lock id in the log with the one you kept, or keep
the variable in a GitHub environment, which only repository administrators can change.

Some things to expect:

- Pull requests from forks get no repository variables on GitHub, so their check fails until someone with access pushes the
  branch.
- If the app takes the framework from a private repository, the workflow needs a token that can read it, for `git` itself:
  both `git clone` and Lake fetch it.
- For a fast program, the audit also runs the workload and checks the limits of the goal, on GitHub's machine. Its speed
  says nothing about yours, and a tight time limit can fail there.

## 5. Switch it on

1. **Compare first.** Run the checked version next to your current code, use the current answer, and log every difference.
   With one right answer per request, each difference is a bug in the old code, a mistake in the conversion, or a rule you
   wrote down wrongly. Settle all of them.
2. **Then use its answers**, for a small share of the traffic at first.
3. **Deploy the program that CI tested**, not one built elsewhere, and only from a run on your protected branch: pull
   requests produce a download too. Unpack it with `tar -xzf <App>-bridge.tgz`, which keeps its permission to run, and
   compare its `sha256sum` with the one in the log. GitHub deletes downloads after a while, so keep a copy of what you
   deploy.

The program runs on the processor type and system it was built on (Linux x86-64 on GitHub's runners). A bridge is large,
because it includes parts of Lean: the template's is about 137 MB, or 39 MB compressed.

**To change the rule**, change the requirements first, approve and sign the new rule
([GUIDE.md](GUIDE.md#6-change-something-or-upgrade)), and update the lock id in the repository variable. After
`mil upgrade`, also update `MIL_REV` in the workflow.

## What this does and does not give you

You get an answer that meets the approved rule for every allowed input, computed by a function that is proven, inside a
program that is tested. For C and C++, the function itself is also tested, not proven. You still rely on these:

- **The rule is what you meant.** Nothing can prove that; your sign-off and the worked examples are the evidence.
- **The bridge reads the request correctly.** It is tested, not proven.
- **Your application sends the right numbers** and uses the answer correctly.
- **The build is honest.** Code that runs while an app compiles could alter the program being built. The tests would see
  wrong answers on the inputs they try, but not a change that waits for a rare input. Review `impl/` as you would any other
  code. (Compiled files from earlier builds are not used.)

See [GUARANTEES.md](GUARANTEES.md) for the audit's own limits.
