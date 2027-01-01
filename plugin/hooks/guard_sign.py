#!/usr/bin/env python3
"""PreToolUse hook: only the user signs, and only `mil-review` writes the page that the user signs.

An agent may not run `mil freeze` or `mil-review --sign`, write a `spec.lock` of its own, or write `rules/REVIEW.md`. The user
types the command in a terminal, or after `!` in Claude Code, where no hook runs. Like the other guards this reads what a
command says; `mil audit --lock <id>`, with the id that the user kept, is what proves a signature.

Exit 0 allows the call; exit 2 blocks it, and the message on stderr is shown to the agent.
"""
import json, os, re, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import shellwrites  # noqa: E402


def signs(cmd):
    """Does a simple command of this shell text run `mil … freeze` or `mil-review … --sign`?"""
    toks = shellwrites.tokens(shellwrites.strip_heredocs(cmd).replace("\n", " ; "))
    if toks is None:  # cannot be read: judge by its words
        return bool(re.search(r"\bmil\b.*\bfreeze\b|\bmil-review\b.*--sign", cmd, re.S))
    for seg in shellwrites.segments(toks):
        names = [os.path.basename(w) for w in seg]
        for i, n in enumerate(names):
            if (n == "mil" and "freeze" in seg[i + 1:i + 4]) or (n == "mil-review" and any(w.startswith("--sign") for w in seg[i + 1:])):
                return True
            # `sh -c "mil freeze …"`
            if " " in seg[i] and i and seg[i - 1] == "-c" and signs(seg[i]):
                return True
    return False


def deny(what):
    sys.stderr.write(f"BLOCKED: {what}. Only the user signs a rule. Leave the part unsigned, and give the user the command that "
                     "rules/REVIEW.md names.\n")
    sys.exit(2)


def main():
    try:
        data = json.load(sys.stdin)
    except Exception:
        sys.exit(0)
    inp, cwd = data.get("tool_input") or {}, data.get("cwd") or os.getcwd()
    if data.get("tool_name") == "Bash":
        cmd = inp.get("command", "")
        if signs(cmd):
            deny("this command signs a rule")
        targets = shellwrites.write_targets(cmd, cwd) or []
    else:
        targets = [shellwrites.resolve(inp.get("file_path") or inp.get("notebook_path") or "", cwd)]
    for t in targets:
        if os.path.basename(t) == "spec.lock":
            deny("spec.lock is the user's signature")
        if t.endswith("/rules/REVIEW.md"):
            deny("rules/REVIEW.md is written by `mil-review`, so that it shows what was really checked")
    sys.exit(0)


if __name__ == "__main__":
    main()
