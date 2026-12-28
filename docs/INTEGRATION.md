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
Start with one small rule where a wrong answer costs money: splitting a tax total across invoice lines,
applying a discount cap, allocating a payment. A good first rule:
- **Is a calculation.** Everything it needs is in the request, with no database, clock or network.
- **Uses whole numbers.** Send money as cents and rates as basis points. The bridge refuses decimals.
- **Can be stated without saying how to compute it**, for example "the shares add up to the total, and
  each is within one cent of its exact value".

```bash
mil init --pure --agent claude InvoiceSplit rules/invoicesplit    # one function
mil init --lib --agent claude Pricing rules/pricing               # several related functions
```
Then follow [GUIDE.md](GUIDE.md) up to `AUDIT PASSED`. For a program that keeps its own data (`mil init`
without a flag), you need no bridge: your application talks to its `serve` command, which the audit's
self-test already covers.

## 2. Fit the bridge to your rule
`mil init --pure` and `--lib` create `bridge/`, already working for the template's example. Change three
files when you replace the example (your agent can do it; you review it):

| File | What it holds |
|---|---|
| `Main.lean` | Reads each field, checks the precondition, calls the proven function. Keep all other logic out: nothing here is proven. |
| `Check.lean` | The checker, for tests only. It judges answers by the frozen spec and must not import the implementation. |
| `cases.py` | Worked examples copied from `REQUIREMENTS.md`, wrong answers, requests to refuse, and a generator of random requests. |

```bash
cd rules/invoicesplit/bridge
lake build && python3 test.py
```
The test sends 20,000 random requests to the program you will ship, and the checker judges every reply.

When you review the bridge, look for these:
- **The precondition is checked before every call.** The proof says nothing about other inputs.
- **`Main.lean` and `Check.lean` read the same field names.** If both misread a field in the same way, only
  the worked examples notice, so use examples where swapping two inputs changes the answer.
- **`random_request` reaches the hard cases:** zero, equal values, empty lists, very large numbers.

## 3. Call it from your application
In Python, copy `bridge/client.py` into your application:
```python
rules = Bridge("/opt/rules/invoicesplit-bridge", timeout=2.0)

try:
    shares = rules.call("splitTax", tax=825, lines=[1000, 2500])
except Refused:    # the rule does not allow these inputs: a bug in the caller, or bad data
    ...
except NoAnswer:   # the program crashed or took too long: retry, or stop
    ...
```
The names above are examples. Three habits matter more than the code:
- **Decide what happens without an answer.** For money, stop and report it. Falling back to an older,
  unproven calculation gives that calculation's bugs back to you, silently.
- **Recheck what is cheap to check**, such as `sum(shares) == 825`. It catches the wrong field being sent.
- **Convert at the edge.** Turn decimals into cents once, before the call, with a rounding rule you chose.

**In another language**, the protocol is one JSON object per line each way. A client must:
1. send one request at a time to each program, and read its answer before the next;
2. stop the program after a timeout, a crash or an interrupted call, and start a new one. Otherwise the
   next call can read the previous call's answer;
3. start its own program in each process (web servers often fork their workers);
4. keep whole numbers exact. JavaScript's `JSON.parse` rounds numbers above 2^53.

## 4. Check it on every change
Outside the MakeItLean checkout, `mil init` also writes `ci/mil-audit.yml`, a GitHub Actions workflow. On
every push it audits the app against your lock id, builds the bridge from the same commit, tests it, and
keeps the tested program as a download.

1. Copy it to `.github/workflows/mil-audit-<App>.yml` at the top of your repository.
2. Add the repository variable it names (`MIL_LOCK_<App>`), with the lock id `mil freeze` printed. An
   agent that can only push code cannot change it there.
3. Require the check before merging, and require a person's review of changes to `.github/`, the app's
   `Spec/` and `spec.lock`, and `bridge/`. **An agent that can change the workflow without review can
   switch the check off.**

Commit the `lake-manifest.json` files, and put `.lake/` in `.gitignore`. If the framework repository is
private, the workflow also needs a token that can read it.

## 5. Switch it on
1. **Compare first.** Run the bridge next to your current code, use the current answer, and log every
   difference. Each one is a bug in the old code, a mistake in the conversion, or a rule you wrote down
   wrongly. Settle all of them.
2. **Then use its answers**, for a small share of the traffic at first.
3. **Deploy the program CI tested**, not one built elsewhere. It runs on the processor type and system it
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
  Review `impl/` as you would any other code.

See [GUARANTEES.md](GUARANTEES.md) for the audit's own limits.
