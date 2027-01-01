"""The bridge client against programs that misbehave: `client_test.py <client.py's directory>`."""
import json, os, signal, sys, tempfile, threading, time, warnings

sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
HERE = os.path.dirname(os.path.abspath(__file__))
from client import Bridge, NoAnswer, Refused

passed = 0
warnings.filterwarnings("ignore", category=DeprecationWarning)  # forking with threads is the point


def check(what, ok):
    global passed
    if not ok: print(f"client_test: FAILED: {what}"); sys.exit(1)
    passed += 1


def raises(kind, f):
    try: f()
    except kind: return True
    return False


KINDS = {"refused": Refused, "no answer": NoAnswer}


def shared(b):
    """The cases every client must pass, whatever its language. After each, the next call gets its own answer."""
    for name, fn, n, want in json.load(open(os.path.join(HERE, "cases.json")))["cases"]:
        start = time.monotonic()
        if want == "the same": ok = b.call(fn, n=n) == n
        else: ok = raises(KINDS[want], lambda: b.call(fn, n=n))
        check(f"{name}: {want}", ok)
        check(f"{name}: reported in time", time.monotonic() - start < 5)
        check(f"{name}: the next call gets its own answer", b.call("echo", n=7) == 7)


with tempfile.TemporaryDirectory() as d:
    program = os.path.join(HERE, "program.py")
    b = Bridge(program, timeout=1.0)
    shared(b)
    # a line too many: never taken for the next call's answer
    b.call("twice", n=1); time.sleep(0.2)
    check("an extra line is nobody's answer", raises(NoAnswer, lambda: b.call("echo", n=8)) and b.call("echo", n=8) == 8)
    for x in (10.0, 1e16, float("nan"), [1, 2.5], {"k": 0.1}):
        check(f"{x} is never sent", raises(TypeError, lambda: b.call("echo", n=x)))
    # a wrapper script: the program it starts must die with it, or its open pipe holds the answer back
    wrapper = os.path.join(d, "wrapper")
    with open(wrapper, "w") as f: f.write(f"#!/bin/sh\n{program}\nexit 0\n")
    os.chmod(wrapper, 0o755)
    w = Bridge(wrapper, timeout=1.0)
    start = time.monotonic()
    check("behind a wrapper script: an answer", w.call("echo", n=4) == 4)
    check("behind a wrapper script: the timeout holds", raises(NoAnswer, lambda: w.call("hang")) and time.monotonic() - start < 2.5)
    w.close()
    check("a field named like the protocol's is refused", raises(TypeError, lambda: b.call("echo", id=3)))
    check("a large request and reply", b.call("echo", n="x" * 5_000_000) == "x" * 5_000_000)
    check("a missing program is an error", raises(NoAnswer, lambda: Bridge(d + "/none").call("echo")))

    wrong = []
    def many(k):
        for i in range(50):
            if b.call("slow", n=k * 1000 + i) != k * 1000 + i: wrong.append((k, i))
    threads = [threading.Thread(target=many, args=(k,)) for k in range(6)]
    for t in threads: t.start()
    for t in threads: t.join()
    check("threads get their own answers", not wrong)

    # the timeout covers the wait for the calls before this one
    waits = []
    def hang():
        start = time.monotonic(); raises(NoAnswer, lambda: b.call("hang")); waits.append(time.monotonic() - start)
    threads = [threading.Thread(target=hang) for _ in range(5)]
    for t in threads: t.start()
    for t in threads: t.join()
    check(f"nobody waits longer than the timeout ({max(waits):.1f} s)", max(waits) < 1.8)

    # a fork while another thread is in a call
    t = threading.Thread(target=lambda: waits.append(b.call("second", n=5))); t.start(); time.sleep(0.15)
    pid = os.fork()
    if pid == 0:
        signal.alarm(5)
        try: os._exit(0 if b.call("echo", n=9) == 9 else 1)
        except BaseException: os._exit(2)
    status = os.waitpid(pid, 0)[1]; t.join()
    check("a fork during a call: both get their own answers", status == 0 and waits[-1] == 5)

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
    real, b._exchange = b._exchange, lambda p, line, end: (p.stdin.write(line), (_ for _ in ()).throw(KeyboardInterrupt))
    check("an interrupt is passed on", raises(KeyboardInterrupt, lambda: b.call("echo", n=1)))
    b._exchange = real
    check("after an interrupt, the next call gets its own answer", b.call("echo", n=2) == 2)
    b.close()
print(f"client_test: {passed} passed, 0 failed")
