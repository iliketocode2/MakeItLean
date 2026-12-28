"""The bridge client against programs that misbehave: `client_test.py <client.py's directory>`."""
import os, sys, tempfile, threading, time

sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
from client import Bridge, NoAnswer, Refused

PROGRAM = """#!/usr/bin/env python3
import json, sys, time
for line in sys.stdin:
    r = json.loads(line)
    f = r["fn"]
    if f == "hang": time.sleep(60)
    if f == "crash": sys.exit(3)
    if f == "half": sys.stdout.write('{"ok": 1'); sys.stdout.flush(); sys.exit(0)
    if f == "garbage": print("Segmentation fault", flush=True); continue
    if f == "refuse": print(json.dumps({"error": "no"}), flush=True); continue
    if f == "slow": time.sleep(0.01)
    print(json.dumps({"ok": r.get("n")}), flush=True)
"""
passed = 0


def check(what, ok):
    global passed
    if not ok: print(f"client_test: FAILED: {what}"); sys.exit(1)
    passed += 1


def raises(kind, f):
    try: f()
    except kind: return True
    return False


with tempfile.TemporaryDirectory() as d:
    program = os.path.join(d, "program")
    with open(program, "w") as f: f.write(PROGRAM)
    os.chmod(program, 0o755)
    b = Bridge(program, timeout=1.0)
    check("an answer", b.call("echo", n=10**40) == 10**40)
    check("a refusal", raises(Refused, lambda: b.call("refuse")))
    for fn in ("hang", "crash", "half", "garbage"):
        start = time.monotonic()
        check(f"{fn}: no answer is an error", raises(NoAnswer, lambda: b.call(fn)))
        check(f"{fn}: reported in time", time.monotonic() - start < 5)
        check(f"{fn}: the next call gets its own answer", b.call("echo", n=7) == 7)
    check("NaN is never sent", raises(ValueError, lambda: b.call("echo", n=float("nan"))))
    check("a missing program is an error", raises(NoAnswer, lambda: Bridge(d + "/none").call("echo")))

    wrong = []
    def many(k):
        for i in range(50):
            if b.call("slow", n=k * 1000 + i) != k * 1000 + i: wrong.append((k, i))
    threads = [threading.Thread(target=many, args=(k,)) for k in range(6)]
    for t in threads: t.start()
    for t in threads: t.join()
    check("threads get their own answers", not wrong)

    # processes forked after the first call, as a web server's workers are
    children = []
    for k in range(4):
        pid = os.fork()
        if pid == 0:
            try: os._exit(0 if all(b.call("slow", n=k * 1000 + i) == k * 1000 + i for i in range(50)) else 1)
            except BaseException: os._exit(2)
        children.append(pid)
    mine = all(b.call("slow", n=-i) == -i for i in range(50))
    check("forked processes get their own answers", mine and all(os.waitpid(p, 0)[1] == 0 for p in children))

    # an interrupted call must not leave its answer for the next one
    real, b._exchange = b._exchange, lambda p, line: (p.stdin.write(line + "\n"), p.stdin.flush(), (_ for _ in ()).throw(KeyboardInterrupt))
    check("an interrupt is passed on", raises(KeyboardInterrupt, lambda: b.call("echo", n=1)))
    b._exchange = real
    check("after an interrupt, the next call gets its own answer", b.call("echo", n=2) == 2)
    b.close()
print(f"client_test: {passed} passed, 0 failed")
