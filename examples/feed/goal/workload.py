"""The workload of the feed server, signed off with the goal. `mil` calls it in its sandbox:

    workload.py inputs <seed>                      the tables and requests of a round, as arguments of Feed.Spec.answers
    workload.py run <program> <inputs> <answers>   start the server on them, compare every response, measure

Line 1 is timed: 8,000 posts by 200 users who follow about 25 others, over 8 connections, 16 requests at a time. All
8,192 timed requests are different, and so are the 512 before them that are not counted, so keeping old responses does not
help. The server is started three times on them. Line 2 is small, not timed, and its posts were not stored in the order of
their times, which a fast server must notice.

The cost is the processor time that the server and every process it started use while it answers, the kernel's work for
its sockets included, divided by the number of requests. A process or thread that comes and goes while the requests are
timed could take its time with it, so a server that starts one then is refused. Work done before `ready` is not in it: `start_ms` limits that. The memory is
the sum of the peaks of its processes that are there at the end: one that was gone before the timing is not in it.
"""
import json, os, random, socket, struct, subprocess, sys, time

CONNECTIONS, PIPELINE, FIRST, TIMED, STARTS, PORT = 8, 16, 512, 8192, 3, 8080


def tables(rng, posts, users, follows, requests, ordered):
    clock, times = 1000, []
    for _ in range(posts): clock += rng.choice([0, 0, 1, 1, 2, 5]); times.append(clock)
    if not ordered: rng.shuffle(times)
    weights = [1 / (i + 1) for i in range(users)]  # a few users write most of the posts
    authors = rng.choices(range(users), weights, k=posts)
    edges = sorted({(rng.randrange(users), rng.randrange(users)) for _ in range(users * follows)})
    asked, seen = [], set()
    while len(asked) < requests:  # three of four ask for the newest posts
        r = (rng.randrange(users + 1), rng.randint(clock + 1, 10**9) if rng.random() < 0.75 else rng.randint(900, clock))
        if r not in seen: seen.add(r); asked.append(r)
    return [authors, times, [f for f, _ in edges], [t for _, t in edges], [u for u, _ in asked], [b for _, b in asked]]


def inputs(seed):
    rng = random.Random(seed)
    for t in (tables(rng, 8000, 200, 25, FIRST + TIMED, True), tables(rng, 300, 20, 5, 512, False)):
        print(" ".join("[" + ",".join(map(str, l)) + "]" for l in t))


def newest():
    """The number of the process or thread that was started last in this sandbox."""
    return int(open("/proc/loadavg").read().split()[-1])


def processes(): return {int(x) for x in os.listdir("/proc") if x.isdigit()}


class Server:
    """The program, on a data file: the numbers of posts and follow rows, then the four columns, as little-endian
    32-bit numbers. It prints `ready` when it accepts connections."""
    def __init__(self, program, t):
        with open("/tmp/feed.data", "wb") as f:
            for l in [[len(t[0]), len(t[2])], *t[:4]]: f.write(struct.pack(f"<{len(l)}I", *l))
        self.others, self.lost, start = processes(), False, time.monotonic()
        self.p = subprocess.Popen([program, "/tmp/feed.data", str(PORT)], stdout=subprocess.PIPE)
        if self.p.stdout.readline() != b"ready\n": sys.exit("the server did not say `ready`")
        self.start_ms = 1000 * (time.monotonic() - start)
    def all(self): return sorted(processes() - self.others)
    def total(self, read):
        """The sum over all its processes. One that ends before it is read is noted: what it used is lost."""
        out = 0
        for p in self.all():
            try: out += read(p)
            except OSError: self.lost = True
        return out
    def cpu(self): return self.total(lambda p: time.clock_gettime((~p << 3) | 2))
    def memory(self):
        def peak(p):
            for l in open(f"/proc/{p}/status"):
                if l.startswith("VmHWM"): return int(l.split()[1]) / 1024
            raise OSError("it has ended, and nobody waited for it")
        return self.total(peak)
    def stop(self):
        self.total(lambda p: os.kill(p, 9) or 0)
        self.p.wait(); end = time.monotonic() + 10
        while self.all() and time.monotonic() < end: time.sleep(0.001)  # (until then the port can still be taken)


def responses(sock, n, left):
    """The next `n` response bodies, with the status in front when it is not 200; and the bytes after them."""
    out, at = [], 0
    while len(out) < n:
        end = left.find(b"\r\n\r\n", at)
        if end >= 0:
            head = left[at:end].lower(); k = head.find(b"content-length:")
            size = int(head[k + 15:].split(b"\r\n", 1)[0]) if k >= 0 else 0
            if len(left) >= end + 4 + size:
                body = left[end + 4:end + 4 + size]
                out.append(body if head.startswith(b"http/1.1 200 ") else head.split(b"\r\n")[0] + b" " + body); at = end + 4 + size; continue
        more = sock.recv(1 << 16)
        if not more: raise ConnectionError("the server closed the connection")
        left = left[at:] + more; at = 0
    return out, left[at:]


def ask(t, answer, first, count):
    """Send requests number `first` to `first + count`; what is wrong with the responses, or None."""
    want, at = [], 0
    while at < len(answer): n = answer[at]; want.append(json.dumps(answer[at + 1:at + 1 + n], separators=(",", ":")).encode()); at += n + 1
    lines = [f"GET /feed?user={u}&before={b} HTTP/1.1\r\nHost: feed\r\n\r\n".encode() for u, b in zip(t[4], t[5])]
    socks = [socket.create_connection(("127.0.0.1", PORT)) for _ in range(CONNECTIONS)]
    for s in socks: s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1); s.settimeout(20)
    left, k = [b""] * CONNECTIONS, 0
    batches = [(b"".join(lines[i:i + PIPELINE]), want[i:i + PIPELINE]) for i in range(first, first + count, PIPELINE)]
    try:
        for _ in range(count // (CONNECTIONS * PIPELINE)):
            sent = []
            for s in socks: b = batches[k]; k += 1; s.sendall(b[0]); sent.append(b[1])
            for i, s in enumerate(socks):
                got, left[i] = responses(s, PIPELINE, left[i])
                if got != sent[i]:
                    j = next(j for j in range(PIPELINE) if got[j] != sent[i][j])
                    return f"wanted {sent[i][j].decode()}, got {got[j][:200].decode('latin-1')}"
    finally:
        for s in socks: s.close()
    return None


def run(program, input_file, answer_file):
    ins = [[json.loads(a) for a in l.split()] for l in open(input_file)]
    answers = [json.loads(l) for l in open(answer_file)]
    s = Server(program, ins[1])
    try: why = ask(ins[1], answers[1], 0, 512)
    finally: s.stop()
    if why: print(json.dumps({"wrong": 1, "why": "posts stored out of order: " + why})); return
    used, memory, start = 0, 0, 0
    for _ in range(STARTS):
        s = Server(program, ins[0])
        try:
            why = ask(ins[0], answers[0], 0, FIRST)
            last, there, before = newest(), s.all(), s.cpu()  # (in this order, and the reverse below: what starts or ends in between is seen)
            why = why or ask(ins[0], answers[0], FIRST, TIMED)
            used += s.cpu() - before; memory = max(memory, s.memory())
            if s.lost or s.all() != there or newest() != last: why = why or "the server started or ended a process or thread while it was timed, or left one that had ended, so its time and memory cannot be counted"
            start = max(start, s.start_ms)
        finally: s.stop()
        if why: break
    print(json.dumps({"wrong": 1 if why else 0, "why": why, "measures": {"cpu_us_per_request": 1e6 * used / (STARTS * TIMED), "peak_memory_mb": memory, "start_ms": start}}))


if __name__ == "__main__":
    if sys.argv[1] == "inputs": inputs(int(sys.argv[2]))
    else: run(*sys.argv[2:5])
