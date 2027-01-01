#!/usr/bin/env python3
"""The Claude Code plug-in works from a project's main folder, on its own.

An installed plug-in is a copy of `plugin/` and nothing else, so this test copies that folder (to a path with a
space in it) and runs the copy: its hooks exactly as `hooks.json` starts them, against a project that is not a
MakeItLean app itself but holds proven parts in `rules/`, and its `mil` and `mil-home` commands.

    python3 -I tests/plugin/plugin_test.py      (exit 0 when every case passes)
"""
import json, os, re, shutil, subprocess, sys, tempfile

ROOT = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
passed, failed = 0, 0


def ok(cond, what):
    global passed, failed
    passed, failed = passed + bool(cond), failed + (not cond)
    if not cond:
        print(f"FAIL {what}")


def write(path, text, mode=None):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)
    if mode:
        os.chmod(path, mode)


def project(base, git):
    """A web app with two proven parts: `feed` is signed, `table` is not."""
    p = os.path.join(base, "git" if git else "nogit", "soccer")
    for part, name in (("feed", "Feed"), ("table", "Table")):
        d = os.path.join(p, "rules", part)
        write(f"{d}/mil.json", "{}\n")
        write(f"{d}/{name}/Spec/Model.lean", "-- spec\n")
        write(f"{d}/impl/{name}Impl/Core.lean", "-- core\n")
    write(f"{p}/rules/feed/spec.lock", "# signed\n0  Feed/Spec/Model.lean\n0  mil.json\n")
    write(f"{p}/rules/PICKS.md", "# picks\n")
    write(f"{p}/app/views.py", "# the app\n")
    if git:
        subprocess.run(["git", "init", "-q", p], check=True)
    return p


def hook_cases(plug, proj, label):
    groups = json.load(open(os.path.join(plug, "hooks", "hooks.json")))["hooks"]["PreToolUse"]

    def run(agent, tool, inp, cwd):
        """What Claude Code does: every hook whose matcher fits; exit 2 from any of them blocks the call."""
        payload = {"tool_name": tool, "cwd": cwd, "tool_input": inp}
        if agent:
            payload["agent_type"] = agent
        codes = []
        for g in groups:
            if re.fullmatch(g["matcher"], tool):
                for h in g["hooks"]:
                    r = subprocess.run(["sh", "-c", h["command"]], input=json.dumps(payload), text=True, capture_output=True,
                                       env={**os.environ, "CLAUDE_PLUGIN_ROOT": plug, "CLAUDE_PROJECT_DIR": proj})
                    codes.append(r.returncode)
        ok(codes and set(codes) <= {0, 2}, f"{label}: {tool}: a hook did not run: {codes}")
        return 2 in codes

    f = lambda rel: os.path.join(proj, rel)
    me = None
    a = lambda r: "makeitlean:mil-" + r
    for agent, tool, inp, blocked, what in [
        # signed files: nobody changes them, whoever asks and from wherever
        (me, "Edit", {"file_path": f("rules/feed/Feed/Spec/Model.lean")}, True, "the main session edits a signed rule"),
        (me, "Write", {"file_path": f("rules/feed/spec.lock")}, True, "the main session writes the lock"),
        (me, "Bash", {"command": "echo x > rules/feed/mil.json"}, True, "a shell command overwrites a signed file"),
        (me, "Bash", {"command": "rm -r rules/feed"}, True, "a shell command deletes a signed part"),
        (me, "Bash", {"command": "rm -r rules"}, True, "a shell command deletes the folder with all parts"),
        (me, "Bash", {"command": "cd rules && sed -i s/a/b/ feed/Feed/Spec/Model.lean"}, True, "sed after a cd"),
        ("general-purpose", "Edit", {"file_path": f("rules/feed/Feed/Spec/Model.lean")}, True, "another agent edits a signed rule"),
        (a("spec-author"), "Edit", {"file_path": f("rules/feed/Feed/Spec/Model.lean")}, True, "the spec author edits a signed rule"),
        # only the user signs
        (me, "Bash", {"command": "mil freeze rules/table/mil.json me"}, True, "the main session signs"),
        (me, "Bash", {"command": "cd rules/table && ~/MakeItLean/cli/.lake/build/bin/mil --short freeze mil.json me"}, True, "signs by the full path"),
        (me, "Bash", {"command": "MIL_HOME=/x mil freeze rules/table/mil.json me 2>&1 | tail -1"}, True, "signs with a variable before it"),
        (me, "Bash", {"command": "bash -c 'mil freeze rules/table/mil.json me'"}, True, "signs in a shell of its own"),
        (a("auditor"), "Bash", {"command": "mil-review --sign Ann rules/table"}, True, "the auditor signs"),
        (me, "Write", {"file_path": f("rules/table/spec.lock")}, True, "writes a signature by hand"),
        (me, "Bash", {"command": "sha256sum rules/table/mil.json > rules/table/spec.lock"}, True, "writes a signature with the shell"),
        (me, "Write", {"file_path": f("rules/REVIEW.md")}, True, "writes the review page by hand"),
        (me, "Bash", {"command": "mil-review"}, False, "makes the review page"),
        (me, "Bash", {"command": "grep -rn freeze docs; mil check rules/table/mil.json"}, False, "only mentions the word"),
        (me, "Bash", {"command": "cat > notes.md <<'X'\nThe user runs: mil freeze rules/table/mil.json\nX"}, False, "writes a note about signing"),
        (me, "Write", {"file_path": f("docs/REVIEW.md")}, False, "writes another REVIEW.md"),
        # the plug-in stays out of the way of everything else
        (me, "Edit", {"file_path": f("app/views.py")}, False, "the main session edits the app"),
        (me, "Write", {"file_path": f("rules/PICKS.md")}, False, "the main session writes the picks"),
        (me, "Edit", {"file_path": f("rules/table/Table/Spec/Model.lean")}, False, "the main session edits an unsigned rule"),
        (me, "Bash", {"command": "mil check rules/feed/mil.json 2>&1 | tail -3"}, False, "a check of a signed part"),
        ("general-purpose", "Write", {"file_path": f("app/models.py")}, False, "another agent writes the app"),
        ("other-plugin:reviewer", "Write", {"file_path": f("app/models.py")}, False, "another plug-in's agent writes the app"),
        # each role writes its own area of a part and nothing else
        (a("spec-author"), "Write", {"file_path": f("rules/table/Table/Spec/Model.lean")}, False, "the spec author writes the rule"),
        (a("spec-author"), "Write", {"file_path": f("rules/table/impl/TableImpl/Core.lean")}, True, "the spec author writes the code"),
        (a("spec-critic"), "Write", {"file_path": f("rules/table/Table/SpecCritic/Critic.lean")}, False, "the critic writes its tests"),
        (a("spec-critic"), "Write", {"file_path": f("rules/table/Table/Spec/Model.lean")}, True, "the critic repairs the rule"),
        (a("implementer"), "Write", {"file_path": f("rules/table/impl/TableImpl/Core.lean")}, False, "the implementer writes the code"),
        (a("implementer"), "Write", {"file_path": f("rules/table/bridge/Main.lean")}, False, "the implementer writes the bridge"),
        (a("implementer"), "Write", {"file_path": f("rules/table/bridge/Check.lean")}, True, "the implementer writes what judges the code"),
        (a("spec-author"), "Write", {"file_path": f("rules/table/bridge/cases.py")}, False, "the spec author writes the cases"),
        (a("implementer"), "Bash", {"command": "echo x > rules/table/Table/Spec/Model.lean"}, True, "the implementer changes the rule"),
        (a("implementer"), "Write", {"file_path": f("app/views.py")}, True, "the implementer writes the app"),
        (a("implementer"), "Write", {"file_path": f("rules/PICKS.md")}, True, "the implementer changes the picks"),
        (a("prover"), "Write", {"file_path": f("rules/table/impl/TableImpl/Proofs.lean")}, False, "the prover writes the proof"),
        (a("prover"), "Write", {"file_path": f("rules/table/impl/TableImpl/Core.lean")}, True, "the prover changes the code"),
        (a("auditor"), "Write", {"file_path": f("rules/table/TRUST.md")}, False, "the auditor writes TRUST.md"),
        (a("auditor"), "Write", {"file_path": f("rules/table/impl/TableImpl/Proofs.lean")}, True, "the auditor changes a proof"),
        (a("prover"), "Write", {"file_path": f("rules/table/FRICTION.md")}, False, "every role writes FRICTION.md"),
    ]:
        for cwd in (proj, os.path.join(proj, "rules", "table")) if tool != "Bash" else (proj,):
            ok(run(agent, tool, inp, cwd) == blocked, f"{label}: {what}: should be {'blocked' if blocked else 'allowed'}")


def commands(plug, base):
    """`mil-home` finds the checkout, `mil` runs its program, and both say what to do when they cannot."""
    bin_ = os.path.join(plug, "bin")
    home = os.path.join(base, "some home")
    fw, other = os.path.join(home, "MakeItLean"), os.path.join(base, "elsewhere")
    os.makedirs(home)

    def run(cmd, *args, **env):
        e = {"PATH": bin_ + ":/usr/bin:/bin", "HOME": home, **env}
        return subprocess.run([os.path.join(bin_, cmd), *args], capture_output=True, text=True, env=e)

    r = run("mil-home")
    ok(r.returncode != 0 and "git clone" in r.stderr and not r.stdout, "no checkout: says how to get one")
    ok(run("mil", "doctor").returncode != 0, "no checkout: mil fails too")
    for d in (fw, other):
        write(f"{d}/lean/MakeItLean/Gates.lean", "")
    ok(run("mil-home").stdout == fw + "\n", "the checkout in the home folder")
    ok(run("mil-home", MIL_HOME=other).stdout == other + "\n", "MIL_HOME comes first")
    r = run("mil-home", MIL_HOME="/nowhere")
    ok(r.returncode != 0 and "/nowhere" in r.stderr, "a wrong MIL_HOME is an error, not a guess")
    r = run("mil", "doctor")
    ok(r.returncode != 0 and "lake build" in r.stderr, "not built: says how to build it")
    write(f"{fw}/cli/.lake/build/bin/mil", '#!/bin/sh\necho "$MIL_HOME|$#|$2"\nexit 7\n', 0o755)
    r = run("mil", "check", "a b/mil.json")
    ok(r.stdout == f"{fw}|2|a b/mil.json\n" and r.returncode == 7, f"mil passes arguments and the exit code on: {r}")


def main():
    r = subprocess.run([sys.executable, "-I", os.path.join(ROOT, "tools", "build_plugin.py"), "--check"], capture_output=True, text=True)
    ok(r.returncode == 0, "plugin/ is up to date: " + r.stdout + r.stderr)
    base = tempfile.mkdtemp(prefix="plugin-test-")
    try:
        plug = os.path.join(base, "installed plugins", "makeitlean")
        shutil.copytree(os.path.join(ROOT, "plugin"), plug)
        for dirpath, dirs, files in os.walk(plug):
            for n in dirs + files:
                ok(not os.path.islink(os.path.join(dirpath, n)), f"{n} is a link: an installed copy may not have its target")
        sys.path.insert(0, os.path.join(plug, "hooks"))
        sys.dont_write_bytecode = True
        import guard_role
        agents = {re.search(r"^name: (\S+)$", open(os.path.join(plug, "agents", n)).read(), re.M).group(1)
                  for n in os.listdir(os.path.join(plug, "agents"))}
        ok(agents == set(guard_role.ROLES), f"every role has an area and every area a role: {agents}")
        for git in (True, False):
            hook_cases(plug, project(base, git), "git" if git else "no git")
        commands(plug, base)
    finally:
        shutil.rmtree(base, ignore_errors=True)
    print(f"plugin_test: {passed} passed, {failed} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
