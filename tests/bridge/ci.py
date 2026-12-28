#!/usr/bin/env python3
"""tests/bridge/ci.py <app> <lock id>: run the steps of the app's `ci/mil-audit.yml` here, as GitHub would:
on a fresh clone of the app's repository, committed below as it is. Everything but installing Lean."""
import os, re, subprocess, sys, tempfile, textwrap

app, lock = os.path.realpath(sys.argv[1]), sys.argv[2]
git = lambda *a, cwd: subprocess.run(["git", "-c", "user.name=ci", "-c", "user.email=ci@example.invalid", *a], cwd=cwd, check=True, capture_output=True, text=True).stdout.strip()
yml = open(os.path.join(app, "ci", "mil-audit.yml")).read()
left = re.findall(r"MIL_FRAMEWORK_\w+|APP_PATH|AppName", yml)
if left: sys.exit(f"FAILED: placeholders left in the workflow: {left}")
top = git("rev-parse", "--show-toplevel", cwd=app)
env = dict(re.findall(r'^  (APP|MIL_URL|MIL_REV): "?([^"\s]+)', yml, re.M))
if env["APP"] != os.path.relpath(app, top): sys.exit(f"FAILED: the workflow looks for the app in {env['APP']}")


def step(name):
    m = re.search(rf"^      - name: {name}\n        run: \|\n((?:          .*\n|\n)+)", yml, re.M)
    return textwrap.dedent(m[1])


with tempfile.TemporaryDirectory(prefix="mil-ci-") as d:
    with open(os.path.join(top, ".gitignore"), "w") as f: f.write(".lake/\n")
    git("add", "-A", cwd=top); git("commit", "-qm", "app", cwd=top)
    git("clone", "-q", top, d + "/repo", cwd=d)
    files = {k: os.path.join(d, k) for k in ("GITHUB_ENV", "GITHUB_PATH")}
    for f in files.values(): open(f, "w").close()
    env = {**{k: v for k, v in os.environ.items() if not k.startswith(("MIL_", "GIT_CONFIG"))}, **env, **files, "RUNNER_TEMP": d}

    def run(name, want_ok=True, **more):
        # what earlier steps left for this one
        e = {**env, **more, **dict(l.split("=", 1) for l in open(files["GITHUB_ENV"]).read().splitlines())}
        e["PATH"] = ":".join(open(files["GITHUB_PATH"]).read().split() + [e["PATH"]])
        p = subprocess.run(["bash", "-e", "-c", step(name)], cwd=d + "/repo", env=e, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if (p.returncode == 0) != want_ok:
            print(p.stdout[-3000:]); sys.exit(f"FAILED: workflow step {name} {more}: exit {p.returncode}")
        return p.stdout

    # only this step can reach the framework's address (all.sh gives one nobody answers): the audit fetches the
    # app's dependencies again, and must take them from the checkout this step makes
    run("Build mil", **{k: v for k, v in os.environ.items() if k.startswith("GIT_CONFIG")})
    if "MIL_LOCK_" not in run("Audit", False, LOCK=""): sys.exit("FAILED: no lock id: the wrong error")
    if "signed-off id" not in run("Audit", False, LOCK="0" * 64): sys.exit("FAILED: a wrong lock id: the wrong error")
    forged = d + f"/repo/{env['APP']}/.lake/build/x"
    os.makedirs(os.path.dirname(forged), exist_ok=True); open(forged, "w").close()
    git("add", "-f", forged, cwd=d + "/repo")
    if "is committed" not in run("Audit", False, LOCK=lock): sys.exit("FAILED: committed build output: the wrong error")
    git("rm", "-qf", forged, cwd=d + "/repo")
    out = run("Audit", LOCK=lock) + run("Bridge")
    for want in ("AUDIT PASSED", "bridge test: PASSED"):
        if want not in out: sys.exit(f"FAILED: the workflow never said {want}")
    # an edited copy of the framework in the app's folder is replaced, not believed
    gates = [os.path.join(p, "Gates.lean") for p, _, fs in os.walk(f"{d}/repo/{env['APP']}/.lake/packages") if "Gates.lean" in fs and p.endswith("/MakeItLean")]
    if len(gates) != 1: sys.exit(f"FAILED: the app's copy of the framework: {gates}")
    honest = open(gates[0]).read(); open(gates[0], "a").write("-- edited\n")
    run("Audit", LOCK=lock)
    if open(gates[0]).read() != honest: sys.exit("FAILED: the audit used an edited copy of the framework")
    got = subprocess.run(f"tar -xzf *-bridge.tgz && echo '{{\"fn\":\"functions\"}}' | ./*-bridge", shell=True, cwd=d, capture_output=True, text=True)
    if '"ok"' not in got.stdout: sys.exit(f"FAILED: the program to download does not run: {got.stderr}")
print("ci/mil-audit.yml: a fresh clone is audited, its bridge passes and the download runs; a missing or wrong lock id and committed build output fail")
