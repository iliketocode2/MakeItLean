#!/usr/bin/env python3
"""Test the bridge program itself: `lake build && python3 test.py [--runs N] [--seed N]`.

The proofs cover the functions, not the program around them. This sends the shipped program the worked
examples, requests it must refuse, and random requests, and has the checker (built from the frozen
spec alone) judge every reply. The requests are in `cases.py`.
"""
import argparse, os, random, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.dont_write_bytecode = True
import cases
from client import Bridge, NoAnswer

BIN = os.path.join(HERE, ".lake", "build", "bin", "appname-")


def fail(why, request=None, reply=None):
    print(f"bridge test: FAILED: {why}")
    if request is not None: print(f"  request: {request}\n  reply:   {reply}")
    sys.exit(1)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--runs", type=int, default=20000)
    ap.add_argument("--seed", type=int, default=random.randrange(10**9), help="default: a new one each time")
    args = ap.parse_args()
    bridge, checker = Bridge(BIN + "bridge", 60), Bridge(BIN + "checker", 60)
    judge = lambda request, reply: checker.ask({"request": request, "reply": reply})

    for fn, a, want in cases.EXAMPLES:
        request = {"fn": fn, **a}
        reply = bridge.ask(request)
        # compared with their types: in Python, True == 1
        if repr(reply) != repr({"ok": want}): fail(f"the worked example says {want}", request, reply)
    for fn, a, wrong in cases.WRONG:
        request, reply = {"fn": fn, **a}, {"ok": wrong}
        if "ok" in judge(request, reply): fail("the checker accepts an answer listed as wrong", request, reply)
    for request in [{"fn": fn, **a} for fn, a in cases.REFUSED] + [None, [], {}]:
        reply = bridge.ask(request)
        if "error" not in reply: fail("this request must be refused", request, reply)

    rng, answered, slowest = random.Random(args.seed), {fn: 0 for fn, _, _ in cases.EXAMPLES}, 0.0
    for _ in range(args.runs):
        fn, a = cases.random_request(rng)
        request = {"fn": fn, **a}
        start = time.perf_counter()
        reply = bridge.ask(request)
        slowest = max(slowest, time.perf_counter() - start)
        verdict = judge(request, reply)
        if "ok" not in verdict: fail(f"{verdict['error']} (--seed {args.seed})", request, reply)
        if "ok" in reply: answered[fn] = answered.get(fn, 0) + 1
    never = [fn for fn, n in answered.items() if n == 0]
    if never: fail(f"the random requests never got an answer from {', '.join(never)}: extend cases.random_request")

    # the client recovers when the program dies
    bridge._process.kill(); bridge._process.wait()
    fn, a, want = cases.EXAMPLES[0]
    if bridge.call(fn, **a) != want: fail("a wrong answer after a restart")
    n = sum(answered.values())
    print(f"bridge test: PASSED ({len(cases.EXAMPLES)} worked examples; {args.runs} random requests, {n} answered and "
          f"{args.runs - n} refused, all as the spec says; slowest {slowest * 1000:.1f} ms; seed {args.seed})")


if __name__ == "__main__":
    try: main()
    except NoAnswer as e: fail(f"no answer: {e}")
