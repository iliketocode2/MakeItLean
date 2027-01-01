# MakeItLean plug-in for Claude Code

The plug-in reads the plan of a whole project, in any language, and picks the few parts that are worth proving correct in
Lean. Claude then builds those parts together with the app, and asks you for one review when everything is finished. It is an
early version: ready-made connections for languages other than Python are still missing.

## Try it
You need Linux or WSL and a built MakeItLean checkout (see the [main README](../README.md)). The plug-in looks for it in
`~/MakeItLean`, or in the folder that `MIL_HOME` names. It installs nothing.

Start Claude Code in your project's main folder:

```bash
claude --plugin-dir ~/MakeItLean/plugin --add-dir ~/MakeItLean
```

`--add-dir` lets the roles read the framework's instructions, which are outside your project. Without it, Claude Code asks you
about those files. It also asks before it runs `mil`, unless you allow
`Bash(mil *)`, `Bash(mil-home)` and `Bash(mil-review)`. Signing stays blocked for agents in any case.

Ask for a plan of a new project and approve it. The plug-in starts by itself after that. You can also start a step yourself:

- `/makeitlean:pick` only chooses, and writes `rules/PICKS.md`. "Nothing here is worth proving" is a common and useful answer.
- `/makeitlean:build` builds the project and its proven parts.

## The one review
Claude does not stop to ask you about details. Where your plan leaves something open, it takes the safer answer and writes it
down. At the end you read `rules/REVIEW.md`: for each part the rule in plain words, the assumptions, and worked examples that
were run through the finished program.

Until you sign, the page says **NOT APPROVED**. To sign, type the command at the end of the page yourself; a hook stops agents
from doing it. If a rule is wrong, say what should happen instead, and that part is built again.

## The report
`mil report` audits every part again and prints one page for the whole project: what is proven, what is tested, what was
measured, and what nobody checked. It fails if any part fails. Before a release, run it with the lock ids that signing printed:

```bash
mil report --locks ~/my-lock-ids
```

## What is in it
| Folder | Contents |
|---|---|
| `skills/` | `pick`: six questions for every part of the plan. `build`: the whole way from the plan to the review |
| `agents/` | five roles: one writes the rule, one attacks it, one writes the code, one proves it, one audits the result |
| `hooks/` | three checks that run before Claude Code edits a file or uses the shell, and a reminder after you approve a plan |
| `bin/` | `mil-review` writes the page and signs it. `mil` runs the checkout's `mil`, and `mil-home` prints where the checkout is |

Each proven part lives in `rules/<part>/`, next to your app.

## What the hooks do
- **Signed files stay as they are.** Once you have signed a part's rule with `mil freeze`, no agent can edit it.
- **Each role writes only its own files.** The one that writes the proof cannot change the rule, and none of them can change
  your app. The one that writes the code cannot change the tests that judge it.
- **Only you sign.** An agent cannot run the signing command, write a signature, or edit the review page.

Everything else is left alone. The hooks read what a command says, so a program that writes files by itself gets past
them. `mil audit` is what notices a changed rule.

## Changing it
`agents/` and three files in `hooks/` (`guard_locked.py`, `guard_role.py`, `shellwrites.py`) are copies. Change the originals in
`.claude/agents/` and `tools/hooks/`, then run `python3 -I tools/build_plugin.py`. The tests are in `tests/plugin/`.
