#!/usr/bin/env python3
"""tests/native/server_test.py <feedd>: what the workload of examples/feed does not try: bad requests, clients that do not
read or send in pieces, no more file descriptors, bad data files."""
import os, resource, socket, struct, subprocess, sys, tempfile, time

program, bad = os.path.abspath(sys.argv[1]), 0
OK = b"HTTP/1.1 200 OK\r\nContent-Length: 7\r\n\r\n[2,1,0]"
GET = b"GET /feed?user=1&before=100 HTTP/1.1\r\n\r\n"
data = lambda *l: b"".join(struct.pack(f"<{len(x)}I", *x) for x in l)
GOOD = data([4, 2], [7, 8, 7, 9], [10, 20, 30, 40], [1, 1], [7, 8])


def check(name, ok, got=""):
    global bad
    print(f"as expected: {name}" if ok else f"FAILED: {name}: {str(got)[:300]}", flush=True); bad += not ok


def free_port():
    with socket.socket() as s: s.bind(("127.0.0.1", 0)); return s.getsockname()[1]


def connect(): s = socket.create_connection(("127.0.0.1", port)); s.settimeout(3); return s


def until(s, n):
    got = b""
    while len(got) < n:
        k = s.recv(n - len(got))
        if not k: break
        got += k
    return got


def rest(s):
    got = b""
    while k := s.recv(1 << 16): got += k
    return got


with tempfile.TemporaryDirectory() as d:
    f = d + "/feed.data"; open(f, "wb").write(GOOD); port = free_port()
    p = subprocess.Popen([program, f, str(port)], stdout=subprocess.PIPE, preexec_fn=lambda: resource.setrlimit(resource.RLIMIT_NOFILE, (40, 40)))
    try:
        assert p.stdout.readline() == b"ready\n"
        s = connect()
        for b in GET: s.sendall(bytes([b]))
        check("a request in single bytes", (g := until(s, len(OK))) == OK, g)
        for name, r in [("another path", b"GET /x HTTP/1.1\r\n\r\n"), ("no number", b"GET /feed?user=&before=1 HTTP/1.1\r\n\r\n"), ("a number of 2^32", b"GET /feed?user=1&before=4294967296 HTTP/1.1\r\n\r\n"),
                        ("a minus sign", b"GET /feed?user=-1&before=1 HTTP/1.1\r\n\r\n"), ("a POST whose body looks like a request", b"POST /feed HTTP/1.1\r\nContent-Length: 42\r\n\r\n" + GET), ("200 KB without an end", b"GET /" + b"x" * 200000)]:
            s = connect(); s.sendall(GET + r)
            try: g = rest(s)
            except OSError as e: g = e
            check(f"{name}: 400, and the connection ends", isinstance(g, bytes) and g.startswith(OK + b"HTTP/1.1 400 ") and g.count(b"HTTP/1.1") == 2, g)
        lazy = connect(); lazy.setblocking(False)
        try:
            for _ in range(400): lazy.send(GET * 1000)
        except BlockingIOError: pass
        s = connect(); s.sendall(GET); check("a client that does not read holds up nobody", (g := until(s, len(OK))) == OK, g)
        lazy.settimeout(3); g = until(lazy, 200 * len(OK)); check("and gets its responses when it does", g == OK * 200, g[-100:]); lazy.close()
        many = [connect() for _ in range(60)]; cpu = lambda: time.clock_gettime((~p.pid << 3) | 2)
        time.sleep(0.2); before = cpu(); time.sleep(1); used = cpu() - before
        check("no file descriptors left: it waits quietly", used < 0.1, f"{used} s in 1 s")
        for m in many[:40]: m.close()
        many[-1].sendall(GET); check("and goes on when some are free", (g := until(many[-1], len(OK))) == OK, g)
    finally: p.kill(); p.wait()
    for name, content, arg in [("a file cut short", GOOD[:-1], None), ("bytes left over", GOOD + b"x", None), ("a count that is too high", data([2**32 - 1, 2]) + GOOD[8:], None), ("a port that is no number", GOOD, "80x"), ("a port above 65535", GOOD, "99999")]:
        open(f, "wb").write(content)
        try: c = subprocess.run([program, f, arg or str(free_port())], capture_output=True, timeout=5).returncode
        except subprocess.TimeoutExpired: c = "it started"
        check(f"{name}: refused", c == 2, c)
sys.exit(f"server: FAILED: {bad}" if bad else print("server: all cases as expected"))
