# Using a proven rule in your application

`mil` proves a function. Your application needs a program it can call. This guide covers the step
between: which rule to choose, how your application calls it, how your repository checks it on every
change, and how to switch it on safely.

```
your application  --one JSON line-->  bridge program  -->  proven function
   (any language)  <--one JSON line--  (bridge/, tested)     (impl/, proven)
```

What each part rests on:

| Part | Where | How it is checked |
|---|---|---|
| The rule | `<App>/Spec/` | you approve it, and `mil freeze` locks it |
| The function | `impl/` | proven to meet the rule (`mil audit`) |
| The bridge | `bridge/` | tested against the rule, and reviewed by a person; **not proven** |
| Your application | your code | your own tests |

## 1. Choose the rule
Start with one small rule where a wrong answer hurts: dividing jobs between workers by their weights,
applying a discount cap, allocating a payment. A good first rule:
- **Is a calculation.** Everything it needs is in the request, with no database, clock or network.
- **Uses whole numbers.** Send milliseconds, not seconds with a decimal point. The bridge refuses decimals.
- **Has exactly one right answer for each request.** "The shares add up to the total, and each is within one
  cent of its exact value" has several: any line could get the leftover cent. A later version of the code
  could move that cent and still pass every check. Say who gets it, for example "round every share down,
  then give the leftover jobs to the first workers, one each".

```bash
mil init --pure --agent claude JobSplit rules/jobsplit    # one function
mil init --lib --agent claude Pricing rules/pricing               # several related functions
```
Then follow [GUIDE.md](GUIDE.md) up to `AUDIT PASSED`. For a program that keeps its own data (`mil init`
without a flag), you need no bridge: your application talks to its `serve` command, which the audit's
self-test already covers.

## 2. Fit the bridge to your rule
`mil init --pure` and `--lib` create `bridge/`, already working for the template's example. `mil` generates the
file that says which code was proven for each function, so run `mil check mil.json` once before you build the
bridge. Change three files when you replace the example (your agent can do it; you review it):

| File | What it holds |
|---|---|
| `Main.lean` | Lists each function with its fields, checks the precondition, calls the proven function by the spec's name (`Impl.splitJobs`). Keep all other logic out: nothing here is proven. |
| `Check.lean` | The checker, for tests only. It judges answers by the frozen spec and must not import the implementation. |
| `cases.py` | Worked examples copied from `REQUIREMENTS.md`, wrong answers, requests to refuse, and a generator of random requests. |

The example's function, `maxOf`, is also named in `mil.json`, `impl/fill.json`, `REQUIREMENTS.md`, `TRUST.md`, and
the files in `<App>/Spec/`, `<App>/SpecCritic/` and `impl/<App>Impl/`.

```bash
cd rules/jobsplit/bridge
lake build && python3 test.py
```
The test sends 20,000 random requests to the program you will ship, and the checker judges every reply. It also
leaves out and mistypes every field of every example, and fails if a function has no examples. `mil audit` builds and
tests the bridge again, from the audited files and with its own copy of the test. `Check.lean` and `cases.py` decide what
counts as right, so they are in `lock_files`: finish them before you sign. **The program to ship is the one it leaves in
`.lake/audited/jobSplit-bridge`** (the app's name with a small first letter).

When you review the bridge, look for these:
- **The precondition is checked before every call.** The proof says nothing about other inputs.
- **`Main.lean` and `Check.lean` read the same field names.** If both misread a field in the same way, only
  the worked examples notice, so use examples where swapping two inputs changes the answer.
- **`random_request` reaches the hard cases:** zero, equal values, empty lists, very large numbers, and lists
  longer than you expect. The test cannot see a mistake that only shows on values it never tries.

## 3. Call it from your application
In Python, copy `bridge/client.py` into your application:
```python
rules = Bridge("/opt/rules/jobsplit-bridge", timeout=2.0)

try:
    shares = rules.call("splitJobs", jobs=825, weights=[1000, 2500])
except Refused:    # the rule does not allow these inputs: a bug in the caller, or bad data
    ...
except NoAnswer:   # the program crashed, was busy or took too long: retry, or stop
    ...
```
The names above are examples. Calls take turns, and `timeout` covers the wait. If many threads call at once,
create several `Bridge` objects. Four habits matter more than the code:
- **Decide what happens without an answer.** Often the best is to stop and report it. Falling back to an older,
  unproven calculation gives that calculation's bugs back to you, silently.
- **Recheck what is cheap to check**, such as `sum(shares) == 825`. It catches the wrong field being sent.
- **Store the result, and do not compute it again later.** An old invoice or a refund should use the amounts
  that were charged, even after the rule changes.
- **Convert at the edge.** Turn decimals into whole numbers of a smaller unit once, before the call, with a rounding rule you chose.

**In another language**, the protocol is one JSON object per line each way. A client must:
1. put a new `id` in each request, and accept only an answer that repeats it. Send one request at a time;
2. stop the program after a timeout, a crash or an interrupted call, and start a new one. Otherwise the
   next call can read the previous call's answer;
3. start its own program in each process (web servers often fork their workers);
4. keep whole numbers exact. JavaScript's `JSON.parse` rounds numbers above 2^53;
5. send whole numbers, never a decimal point. The program refuses `10.5`, but `1e3` is a whole number to it.

## 4. Check it on every change
Outside the MakeItLean checkout, `mil init` also writes `ci/mil-audit.yml`, a GitHub Actions workflow. On
every push it audits the app against your lock id, bridge included, and keeps the audited program as a download. Run `mil init` inside your repository (after `git init`), so that the
workflow knows where the app is; otherwise correct its `APP` line.

1. Copy it to `.github/workflows/mil-audit-<App>.yml` at the top of your repository.
2. Add the repository variable it names (`MIL_LOCK_<App>`), with the lock id `mil freeze` printed.
   **Anyone who can push to the repository can change such a variable** (GitHub asks only for write access). If an
   agent has a token with that access, compare the lock id in the log with the one you kept, or keep the variable
   in a GitHub environment, which only repository administrators can change.
3. Require the check before merging, and require a person's review of changes to `.github/`, the app's
   `Spec/` and `spec.lock`, and `bridge/`. **An agent that can change the workflow without review can
   switch the check off.**

Commit the `lake-manifest.json` files, and put `.lake/` in `.gitignore`: the workflow refuses committed build
output. Pull requests from forks get no repository variables on GitHub, so their check fails until someone
with access pushes the branch. If the framework repository is private, the workflow also needs a token that
can read it, for `git` itself: both `git clone` and Lake fetch it.

## 5. Switch it on
1. **Compare first.** Run the bridge next to your current code, use the current answer, and log every
   difference. With one right answer per request, each one is a bug in the old code, a mistake in the
   conversion, or a rule you wrote down wrongly. Settle all of them.
2. **Then use its answers**, for a small share of the traffic at first.
3. **Deploy the program CI tested**, not one built elsewhere, and only from a run on your protected branch: pull
   requests produce a download too. Unpack it with `tar -xzf <App>-bridge.tgz`, which keeps its permission to
   run, and compare its `sha256sum` with the one in the log. GitHub deletes downloads after a while, so keep a
   copy of what you deploy. It runs on the processor type and system it
   was built on (Linux x86-64 on GitHub's runners). The template's program is about 137 MB, or 39 MB
   compressed, because it includes parts of Lean.

**To change the rule**, change the requirements first, approve the new spec, freeze it, and update the
lock id in the repository variable. After `mil upgrade`, also update `MIL_REV` in the workflow.

## What this does and does not give you
You get an answer that meets the approved rule for every allowed input, computed by a program tested
against that rule. You still rely on these:
- **The rule is what you meant.** Nothing can prove that; your sign-off and the worked examples are the
  evidence.
- **The bridge reads the request correctly.** It is tested, not proven.
- **Your application sends the right numbers** and uses the answer correctly.
- **The build is honest.** Code that runs while an app compiles could alter the program being built. The
  tests would see wrong answers on the inputs they try, but not a change that waits for a rare input.
  Review `impl/` as you would any other code. (Compiled files from earlier builds are not used.)

See [GUARANTEES.md](GUARANTEES.md) for the audit's own limits.
