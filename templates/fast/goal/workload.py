"""The workload of AppName, signed off with the goal. `mil` calls it in its sandbox:

    workload.py inputs <seed>                      the series of a round, each as the argument of AppName.Spec.largestRise
    workload.py run <program> <inputs> <answers>   start the program, compare every answer, measure

TEMPLATE: replace it with the use you want your program to be good at, because it will become good at exactly this.

Nothing the program could use early is within its reach: `mil` passes the series and the answers through pipes that are
empty before it starts, every round has new numbers, and no timed series comes twice. So keeping old answers does not help.

1. 60 series that are not timed: empty ones, one reading, the largest number there is, and one of 8,000 readings. Then a
   line of 600,000 characters: a buffer of a fixed size goes wrong only on lines longer than you would think of.
2. Input that must be refused, each kind in a run of its own.
3. Timed: 400 other series of 500 readings, with numbers of all sizes.

The cost is the processor time of the timed run, starting the program included, divided by the number of readings. A laptop
can be twice as fast in one second as in the next, so `goal.json` asks for many short rounds, in which the old and the new
program run right after each other, and not for a few long ones. Work
done by another process or thread could escape that clock, so a program that starts one is an error here. If yours needs
them, measure elapsed time instead, or count all of them.
"""
import json, os, random, subprocess, sys

EXAMPLE, ANSWER = [1, 5], "4"  # one series and the right answer to it: change the answer when you change the rule
LONG = EXAMPLE[:1] * 300_000 + EXAMPLE  # a very long one with the same answer: change this, too
SHORT, TIMED, READINGS, TOP = 60, 400, 500, 2**32 - 1
REFUSED = [b"1 x", b"x", b"1  2", b" 1 2", b"1 2 ", b" ", b"-1 2", b"+1 2", b"1.5", b"1,2", b"1\t2", b"1 2\r", b"1\x002", b"4294967296 5",
           b"18446744073709551617 5", b"9" * 40, b"7 " * 5000 + b"4294967296", b"7 " * 5000 + b"x"]


def inputs(seed):
    rng = random.Random(seed)
    series = [[], [TOP], [0, TOP], [TOP, 0]]
    while len(series) < SHORT - 1: series.append([rng.choice([0, 1, TOP, rng.randint(0, 50), rng.randint(0, TOP)]) for _ in range(rng.randint(0, 12))])
    series.append([rng.randint(0, TOP) for _ in range(8000)])
    for k in range(TIMED):
        size = 10 ** (2 + 7.6 * k / TIMED)  # readings around this, from three digits to ten
        r, one = rng.uniform(0.5, 1) * size, []
        for _ in range(READINGS): r = min(max(r + rng.uniform(-0.02, 0.02) * size, 0), TOP); one.append(int(r))
        series.append(one)
    for one in series: print(json.dumps(one, separators=(",", ":")))


def text(series): return "".join(" ".join(map(str, one)) + "\n" for one in series).encode()


def start(program, given):
    """What the program prints, what it says about errors, its exit code, and what it used. `given`: a file or its text."""
    if isinstance(given, bytes):
        open("/tmp/readings", "wb").write(given); given = "/tmp/readings"
    i = os.open(given, os.O_RDONLY)
    with open("/tmp/answers", "wb") as o, open("/tmp/errors", "wb") as e: p = subprocess.Popen([program], stdin=i, stdout=o, stderr=e)
    _, status, used = os.wait4(p.pid, 0); p.returncode = os.waitstatus_to_exitcode(status); os.close(i)
    # the last field is the newest process or thread in this sandbox: it must still be the program itself
    if int(open("/proc/loadavg").read().split()[-1]) != p.pid: raise ValueError("it started another process or thread, whose time would not be counted")
    return open("/tmp/answers", "rb").read(), open("/tmp/errors", "rb").read(), p.returncode, used


def compare(series, answers, out):
    """The first answer that is wrong, or None."""
    got, want = out.decode("latin-1").split("\n"), answers + [""]
    for k in range(max(len(got), len(want))):
        g, w = (l[k] if k < len(l) else "nothing" for l in (got, want))
        if g != w: return f"wanted {w!r}, got {g[:100]!r} for series {k + 1}, {json.dumps(series[k])[:120] if k < len(series) else 'which does not exist'}"


def check(program, series, answers, given):
    """Right answers and a normal end, or ValueError. Returns what the run used."""
    out, _, code, used = start(program, given); why = compare(series, answers, out)
    if code: why = f"exit code {code}" + (f"; {why}" if why else "")
    if why: raise ValueError(why)
    return used


def refuse(program, given, what):
    out, said, code, _ = start(program, given)
    if (out, code, bool(said)) != (ANSWER.encode() + b"\n", 1, True): raise ValueError(f"{what}: wanted the answer {ANSWER} to the line before, a message and exit code 1, got {out[:60]!r}, {said[:60]!r} and {code}")


def run(program, input_file, answer_file):
    # (each can be read once, and both must be read before the program starts)
    series, answers = [json.loads(l) for l in open(input_file)], open(answer_file).read().split()
    short, right = series[:SHORT], answers[:SHORT]
    try:
        check(program, short, right, text(short))
        check(program, short + [EXAMPLE], right + [ANSWER], text(short + [EXAMPLE])[:-1])  # the last line may end without a line break
        check(program, [LONG, EXAMPLE], [ANSWER, ANSWER], text([LONG, EXAMPLE]))
        check(program, [], [], b"")
        for bad in REFUSED: refuse(program, text([EXAMPLE]) + bad + b"\n2 9\n", f"the line {bad if len(bad) < 50 else b'... ' + bad[-20:]!r} must be refused")
        used = check(program, series[SHORT:], answers[SHORT:], text(series[SHORT:]))
    except ValueError as e: print(json.dumps({"wrong": 1, "why": str(e)})); return
    print(json.dumps({"wrong": 0, "measures": {
        "cpu_ns_per_reading": 1e9 * (used.ru_utime + used.ru_stime) / (TIMED * READINGS),
        "peak_memory_mb": used.ru_maxrss / 1024}}))  # (never below the memory of this script, about 10 MB)


if __name__ == "__main__":
    if sys.argv[1] == "inputs": inputs(int(sys.argv[2]))
    else: run(*sys.argv[2:5])
