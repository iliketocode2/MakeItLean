"""The workload of AppName, signed off with the goal. `mil` calls it in its sandbox:

    workload.py inputs <seed>                      the series of a round, each as the argument of AppName.Spec.largestRise
    workload.py run <program> <inputs> <answers>   start the program, compare every answer, measure

TEMPLATE: replace it with the use you want your program to be good at, because it will become good at exactly this.

First come 60 short series, not timed: empty ones, one reading, the largest number there is. Then the program is started
once more on 40 series of 3,000 readings each, and that run is timed. Every round has new numbers, and no series comes
twice in one, so keeping old answers does not help.

The cost is the processor time of the whole run, starting the program included, and of every process it waited for,
divided by the number of readings. A process it leaves behind would not be counted, so that is an error.
"""
import json, os, random, subprocess, sys

SHORT, TIMED, READINGS, TOP = 60, 40, 3000, 2**32 - 1


def inputs(seed):
    rng = random.Random(seed)
    series = [[], [TOP], [0, TOP], [TOP, 0]]
    while len(series) < SHORT: series.append([rng.choice([0, 1, TOP, rng.randint(0, 50), rng.randint(0, TOP)]) for _ in range(rng.randint(0, 12))])
    for _ in range(TIMED):
        r, one = rng.randint(10**5, 10**6), []
        for _ in range(READINGS): r = max(r + rng.randint(-1000, 1000), 0); one.append(r)
        series.append(one)
    for one in series: print(json.dumps(one, separators=(",", ":")))


def processes(): return {x for x in os.listdir("/proc") if x.isdigit()}


def start(program, series):
    """What the program prints for these series, what is wrong with how it ended (or None), and what it used."""
    open("/tmp/readings", "w").write("".join(" ".join(map(str, one)) + "\n" for one in series))
    others = processes()
    with open("/tmp/readings", "rb") as i, open("/tmp/answers", "wb") as o: p = subprocess.Popen([program], stdin=i, stdout=o)
    _, status, used = os.wait4(p.pid, 0); p.returncode = os.waitstatus_to_exitcode(status)
    why = f"exit code {p.returncode}" if p.returncode else "left a process behind" if processes() - others else None
    return open("/tmp/answers", errors="replace").read(), why, used


def ask(program, series, answers):
    out, why, used = start(program, series)
    got, want = out.split("\n"), answers + [""]
    if got != want:
        k = next((k for k, (g, w) in enumerate(zip(got, want)) if g != w), min(len(got), len(want)))
        why = f"series {json.dumps(series[k])[:200] if k < len(series) else '(none left)'}: wanted {(want + ['nothing'])[k]!r}, got {(got + ['nothing'])[k][:100]!r}" + (f" ({why})" if why else "")
    return why, used


def run(program, input_file, answer_file):
    answers = open(answer_file).read().split()  # (it can be read once, and must be before the program starts)
    series = [json.loads(l) for l in open(input_file)]
    why, _ = ask(program, series[:SHORT], answers[:SHORT])
    if not why:  # a line that is not a series ends the program with an error, after the answers before it
        with subprocess.Popen([program], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as p: out = p.communicate(b"1 5\n1 x\n2 9\n")[0]
        if out != b"4\n" or p.returncode != 1: why = f"for the lines 1 5, 1 x and 2 9: wanted 4 and exit code 1, got {out[:100]!r} and {p.returncode}"
    if why: print(json.dumps({"wrong": 1, "why": why})); return
    why, used = ask(program, series[SHORT:], answers[SHORT:])
    print(json.dumps({"wrong": 1 if why else 0, "why": why, "measures": {
        "cpu_ns_per_reading": 1e9 * (used.ru_utime + used.ru_stime) / (TIMED * READINGS),
        "peak_memory_mb": used.ru_maxrss / 1024}}))  # (never below the memory of this script, about 10 MB)


if __name__ == "__main__":
    if sys.argv[1] == "inputs": inputs(int(sys.argv[2]))
    else: run(*sys.argv[2:5])
