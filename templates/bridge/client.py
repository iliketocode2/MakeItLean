"""Call the bridge from Python: copy this file into your application (standard library only).

    rules = Bridge("/opt/rules/appname-bridge")          # one per process; threads may share it
    rules.call("maxOf", a=3, b=5)                        # 5

It keeps one bridge program running, stops it when an answer takes too long, and starts a fresh one
for the next call. It never returns a guess: without an answer it raises.
"""
import json, os, subprocess, threading


class Refused(Exception):
    """The bridge refused the request: a field is wrong, or the rule does not allow these inputs."""


class NoAnswer(Exception):
    """The bridge did not start, crashed or took too long. Nothing was decided; calling again is safe."""


class Bridge:
    def __init__(self, program, timeout=5.0):
        self.program, self.timeout = program, timeout
        self._lock, self._process, self._owner = threading.Lock(), None, None

    def call(self, fn, **arguments):
        reply = self.ask({"fn": fn, **arguments})
        if "ok" in reply: return reply["ok"]
        raise Refused(reply["error"])

    def ask(self, request):
        """One request, as a dictionary; the reply, `{"ok": …}` or `{"error": …}`."""
        line = json.dumps(request, allow_nan=False)
        with self._lock:
            try:
                p = self._running()
                reply = json.loads(self._exchange(p, line))
            except (OSError, ValueError) as e:
                self._stop()
                raise NoAnswer(f"{self.program}: {e}") from e
            except BaseException:  # e.g. Ctrl-C: the next call must not read this one's answer
                self._stop()
                raise
        return reply

    def close(self):
        with self._lock: self._stop()

    def _running(self):
        # after a fork (a web server's workers) the program still belongs to the parent: start our own
        if self._owner != os.getpid(): self._process = None
        if self._process is None or self._process.poll() is not None:
            self._stop()
            self._process = subprocess.Popen([self.program], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                             text=True, encoding="utf-8")
            self._owner = os.getpid()
        return self._process

    def _exchange(self, p, line):
        late = threading.Event()
        timer = threading.Timer(self.timeout, lambda: (late.set(), p.kill()))
        timer.start()
        try:
            p.stdin.write(line + "\n"); p.stdin.flush()
            reply = p.stdout.readline()
        finally:
            timer.cancel(); timer.join()
        if late.is_set(): raise OSError(f"no answer within {self.timeout} s")
        if not reply.endswith("\n"): raise OSError(f"the program stopped (exit code {p.wait()})")
        return reply

    def _stop(self):
        p, self._process = self._process, None
        if p is None: return
        p.kill(); p.wait()
        for pipe in (p.stdin, p.stdout):
            try: pipe.close()
            except OSError: pass
