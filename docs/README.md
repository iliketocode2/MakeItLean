# Documentation

New here? Read the [front page](../README.md), then do [your first run](START.md).

| You want to | Read |
|---|---|
| **Start** | |
| try it on a small example | [START.md](START.md) |
| install it, natively or in a container | [GUIDE.md](GUIDE.md#1-install) |
| choose a template for your program | [GUIDE.md](GUIDE.md) |
| **Build** | |
| make a program fast: rule, goal, design, C++, improvement | [OPTIMIZE.md](OPTIMIZE.md) |
| approve the requirements and the rule, and know what to look for | [GUIDE.md](GUIDE.md) |
| call a proven function from your application, and check it in CI | [INTEGRATION.md](INTEGRATION.md) |
| **Look up** | |
| a command, a flag, an environment variable, an exit code or an output file | [COMMANDS.md](COMMANDS.md) |
| an error message | [TROUBLESHOOTING.md](TROUBLESHOOTING.md) |
| **Decide how far to trust a result** | |
| what an audit checks, what it misses, and what is always trusted | [GUARANTEES.md](GUARANTEES.md) |
| **Keep up** | |
| which versions work together, and how to upgrade a program | [COMPATIBILITY.md](COMPATIBILITY.md) |
| what changed in each version | [CHANGELOG.md](../CHANGELOG.md) |

## What is in the repository

| Path | What |
|---|---|
| [`examples/`](../examples) | `feed` (a fast web server), `kvstore` (LeanKV, a key-value store that survives crashes), `counter` (a small program on that store), `ledger` (a larger one, with an HTTP interface in TypeScript) |
| [`templates/`](../templates) | what `mil init` copies: `fast`, `lib`, `pure`, and `app` for a program that keeps data on disk |
| [`agents/AGENTS.md`](../agents/AGENTS.md) | the instructions for coding agents. The agents' roles are in `.claude/agents/`, the hooks that protect signed files in `tools/hooks/` |
| [`knowledge/`](../knowledge) | what agents need to know about Lean, and an index of reusable proofs |
| [`cli/`](../cli), [`tools/`](../tools) | `mil` itself, in Lean, and its test and measuring tools, in Python |
| [`lean/`](../lean) | the checks on the rule and the proofs |
| [`tests/`](../tests) | `all.sh` runs every check. `cheats/` holds the known ways to a false pass, each of which must be rejected |
| [`bench/`](../bench), [`background/`](../background) | the project's own experiments, and papers it started from |

## History

These pages record how the project came about. You don't need them to use it, and parts of them are out of date.

| Page | What |
|---|---|
| [PLAN.md](PLAN.md) | the first plan and its decisions |
| [RESEARCH.md](RESEARCH.md) | earlier work by others, and the sources |
| [PHASE2.md](PHASE2.md) | turning the first program into a framework |
| [PHASE3.md](PHASE3.md) | several agents with separate roles, and a part that is not in Lean |
| [PHASE4.md](PHASE4.md) | the plan for the evaluation |
| [RESULTS.md](RESULTS.md) | the results of that evaluation, including where the framework did not help |
| [PHASE5.md](PHASE5.md) | repairs after a critical review |
| [PHASE6.md](PHASE6.md) | attacks on the checks, and work since then |
