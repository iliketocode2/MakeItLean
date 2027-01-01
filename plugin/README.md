# MakeItLean plug-in for Claude Code

The plug-in reads the plan of a whole project, in any language, and picks the few parts that are worth proving correct in
Lean. It is unfinished: today it picks the parts and provides the roles that prove them, but you still start each step
yourself.

## Try it
You need Linux or WSL and a built MakeItLean checkout (see the [main README](../README.md)). The plug-in looks for it in
`~/MakeItLean`, or in the folder that `MIL_HOME` names. It installs nothing.

Start Claude Code in your project's main folder:

```bash
claude --plugin-dir ~/MakeItLean/plugin --add-dir ~/MakeItLean
```

`--add-dir` lets the roles read the framework's instructions, which are outside your project. Without it, Claude Code asks you
about those files. It also asks before it runs `mil`, unless you allow `Bash(mil *)`.

Then ask for a plan, and when it is finished:

```
/makeitlean:pick
```

The answer is in `rules/PICKS.md`. "Nothing here is worth proving" is a common and useful one.

## What is in it
| Folder | Contents |
|---|---|
| `skills/pick/` | how to choose: six questions for every part of the plan |
| `agents/` | five roles: one writes the rule, one attacks it, one writes the code, one proves it, one audits the result |
| `hooks/` | two checks that run before Claude Code edits a file or uses the shell |
| `bin/` | `mil`, which runs the checkout's `mil`, and `mil-home`, which prints where the checkout is |

Each proven part lives in `rules/<part>/`, next to your app.

## What the hooks do
- **Signed files stay as they are.** Once you have signed a part's rule with `mil freeze`, no agent can edit it.
- **Each role writes only its own files.** The one that writes the proof cannot change the rule, and none of them can change
  your app.

Everything else is left alone. The hooks read what a command says, so a program that writes files by itself gets past
them. `mil audit` is what notices a changed rule.

## Changing it
`agents/` and the Python files in `hooks/` are copies. Change the originals in `.claude/agents/` and `tools/hooks/`, then
run `python3 -I tools/build_plugin.py`. The test is `python3 -I tests/plugin/plugin_test.py`.
