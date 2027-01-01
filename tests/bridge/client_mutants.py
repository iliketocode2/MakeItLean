#!/usr/bin/env python3
"""client_mutants.py: `client_test.ts` must fail for every bug planted here in the TypeScript client."""
import os, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
SOURCE = open(os.path.join(HERE, "../../templates/bridge/client.ts")).read()
BUGS = [  # what goes wrong, old, new
    ("any answer is taken for this one's", '"id" in reply && reply.id === id', '"id" in reply'),
    ("ok beside error is taken", '["ok", "error"].includes(Object.keys(rest).join())', '"ok" in rest || "error" in rest'),
    ("large answers are rounded", "return BigInt(context.source)", "return value"),
    ("rounded numbers are sent", "if (Number.isSafeInteger(x)) return", "if (Number.isInteger(x)) return"),
    ("decimals are sent", "if (Number.isSafeInteger(x)) return", "if (Number.isFinite(x)) return"),
    ("a date is sent as {}", "[Object.prototype, null].includes(Object.getPrototypeOf(x))", "true"),
    ("the program goes on after a timeout", "setTimeout(() => this.#fail(`no answer within ${this.timeoutMs} ms`), this.timeoutMs)", "setTimeout(() => { this.#current = null; this.#reject(job, `late`); this.#next(); }, this.timeoutMs)"),
    ("the wait for earlier calls is not counted", "if (!job) return;\n    this.#current = job;", "if (!job) return;\n    clearTimeout(job.timer); job.timer = setTimeout(() => this.#fail(`late`), this.timeoutMs); this.#current = job;"),
    ("calls that waited too long each start a program", "performance.now() > job.end - 2", "false"),
    ("two requests at a time", "if (this.#current) return;", ""),
    ("only the wrapper is stopped", 'process.kill(-child.pid, "SIGKILL")', 'child.kill("SIGKILL")'),
    ("the application never ends", "child.unref();", ""),
    ("half of a large answer is read", "if (data.at(-1) !== 10) return;", ""),
    ("an extra line is kept", 'if (!job) return this.#fail("a line that nobody asked for");', "if (!job) { this.#received.push(data); return; }"),
    ("close forgets the calls that wait", 'for (const job of waiting) this.#reject(job, "closed");', ""),
    ("a refusal looks like an answer", "throw new Refused(String(reply.error))", "return reply.error"),
    ("an old program's end stops the new one", "if (child === this.#child) this.#fail(why);", "this.#fail(why);"),
]


def missed(bug):
    what, old, new = bug
    assert SOURCE.count(old) == 1, f"nothing to change for: {what}"
    with tempfile.TemporaryDirectory() as d:
        with open(os.path.join(d, "client.ts"), "w") as f: f.write(SOURCE.replace(old, new))
        try: return subprocess.run(["node", os.path.join(HERE, "client_test.ts"), d], capture_output=True, timeout=40).returncode == 0
        except subprocess.TimeoutExpired: return False


with ThreadPoolExecutor(4) as pool: survivors = [b[0] for b, m in zip(BUGS, pool.map(missed, BUGS)) if m]
if survivors: sys.exit(f"FAILED: client_test.ts missed planted bugs: {'; '.join(survivors)}")
print(f"client_mutants: {len(BUGS)} planted bugs in client.ts caught")
