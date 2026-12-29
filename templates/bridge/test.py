#!/usr/bin/env python3
"""Test the bridge program itself: `lake build && python3 test.py [--runs N] [--seed N]`.

The proofs cover the functions, not the program around them. This sends the shipped program the worked
examples, requests it must refuse, and random requests, and has the checker (built from the frozen
spec alone) judge every reply. The requests are in `cases.py`.
"""
import argparse, json, os, random, re, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.dont_write_bytecode = True
import cases
from client import Bridge, NoAnswer, Refused

BIN = os.path.join(HERE, ".lake", "build", "bin", "appname-")


def fail(why, request=None, reply=None):
    print(f"bridge test: FAILED: {why}")
    if request is not None: print(f"  request: {request}\n  reply:   {reply}")
    sys.exit(1)


def same(a, b):  # as JSON: in Python, True == 1
    return json.dumps(a, sort_keys=True) == json.dumps(b, sort_keys=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--runs", type=int, default=20000)
    ap.add_argument("--seed", type=int, default=random.randrange(10**9), help="default: a new one each time")
    args = ap.parse_args()
    bridge, checker = Bridge(BIN + "bridge", 60), Bridge(BIN + "checker", 60)

    def problem(request, reply):
        """What the checker holds against a reply, or None."""
        try: checker.call("check", request=request, reply=reply)
        except Refused as e: return str(e)

    # which function was proven is decided by `mil`, in the module it generates
    source = open(os.path.join(HERE, "Main.lean")).read()
    code = re.sub(r'"(?:\\.|[^"\\])*"|/-.*?-/|--[^\n]*', "", source, flags=re.S)
    if "import AppNameSol.Holes" not in code or "AppNameImpl" in code:
        fail("Main.lean must call the functions by the spec's names, from AppNameSol.Holes, not from AppNameImpl")
    functions = dict(bridge.call("functions"))
    for name in functions:
        for what, l in (("EXAMPLES", cases.EXAMPLES), ("WRONG", cases.WRONG)):
            if name not in [c[0] for c in l]: fail(f"cases.{what} has nothing for {name}")

    refuse = [{"fn": fn, **a} for fn, a in cases.REFUSED] + [{}, {"fn": 1}]
    for fn, a, want in cases.EXAMPLES:
        request = {"fn": fn, **a}
        reply = bridge.ask(request)
        if not same(reply, {"ok": want}): fail(f"the worked example says {want}", request, reply)
        for f in a:  # each field left out, and of a type no field has
            refuse += [{k: v for k, v in request.items() if k != f}, {**request, f: {"not": "this"}}]
        refuse.append({**request, "no_such_field": 0})
    for fn, a, wrong in cases.WRONG:
        request, reply = {"fn": fn, **a}, {"ok": wrong}
        if not problem(request, reply): fail("the checker accepts an answer listed as wrong", request, reply)
    for request in refuse:
        reply = bridge.ask(request)
        if "error" not in reply: fail("this request must be refused", request, reply)

    rng, answered, slowest = random.Random(args.seed), dict.fromkeys(functions, 0), 0.0
    for _ in range(args.runs):
        fn, a = cases.random_request(rng)
        request = {"fn": fn, **a}
        start = time.perf_counter()
        reply = bridge.ask(request)
        slowest = max(slowest, time.perf_counter() - start)
        why = problem(request, reply)
        if why: fail(f"{why} (--seed {args.seed})", request, reply)
        if "ok" in reply: answered[fn] += 1
    never = [fn for fn, n in answered.items() if n == 0]
    if never: fail(f"the random requests never got an answer from {', '.join(never)}: extend cases.random_request")

    n = sum(answered.values())
    print(f"bridge test: PASSED ({len(functions)} functions, {len(cases.EXAMPLES)} worked examples, {len(refuse)} requests "
          f"refused; {args.runs} random requests, {n} answered and {args.runs - n} refused, all as the spec says; "
          f"slowest {slowest * 1000:.1f} ms; seed {args.seed})")


if __name__ == "__main__":
    try: main()
    except NoAnswer as e: fail(f"no answer: {e}")
