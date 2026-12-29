"""Call the bridge from Python: copy this file into your application (standard library only).

    rules = Bridge("/opt/rules/appname-bridge", timeout=2.0)    # threads and forked workers may share it
    rules.call("maxOf", a=3, b=5)                               # 5

It keeps one bridge program running and starts a fresh one after a crash or a timeout. It never returns a
guess: without an answer to this very request it raises. `timeout` covers the whole call, including the
wait for other threads' calls.
"""
import itertools, json, os, signal, subprocess, threading, time, weakref


class Refused(Exception):
    """The bridge refused the request: a field is wrong, or the rule does not allow these inputs."""


class NoAnswer(Exception):
    """No trustworthy answer: the bridge did not start, crashed, was busy or took too long. Nothing was
    decided; calling again is safe."""


class Bridge:
    def __init__(self, program, timeout=5.0):
        self.program, self.timeout = program, timeout
        self._ids = itertools.count(1)
        self._new_process()
        if hasattr(os, "register_at_fork"):
            me = weakref.ref(self)
            os.register_at_fork(after_in_child=lambda: me() and me()._new_process())

    def _new_process(self):
        # also in a forked child: the program, and a call another thread was making, are the parent's
        self._lock, self._process = threading.Lock(), None

    def call(self, fn, /, **arguments):
        if arguments.keys() & {"fn", "id"}: raise TypeError("`fn` and `id` are the protocol's own fields")
        reply = self.ask({"fn": fn, **arguments})
        if "ok" in reply: return reply["ok"]
        raise Refused(reply["error"])

    def ask(self, request):
        """One request, as a dictionary; the reply, `{"ok": …}` or `{"error": …}`."""
        _no_floats(request)
        request = {**request, "id": next(self._ids)}
        line = json.dumps(request).encode() + b"\n"
        end, lock = time.monotonic() + self.timeout, self._lock
        if not lock.acquire(timeout=self.timeout): raise NoAnswer(f"{self.program}: busy for {self.timeout} s")
        try:
            reply = json.loads(self._exchange(self._running(), line, end))
            if not isinstance(reply, dict) or reply.pop("id", None) != request["id"] or list(reply) not in (["ok"], ["error"]):
                raise ValueError("the program's answer is not an answer to this request")
            return reply
        except (OSError, ValueError, RecursionError) as e:
            self._stop()
            raise NoAnswer(f"{self.program}: {e}") from e
        except BaseException:  # e.g. Ctrl-C: the next call must not read this one's answer
            self._stop()
            raise
        finally: lock.release()

    def close(self):
        with self._lock: self._stop()

    def _running(self):
        if self._process is None or self._process.poll() is not None:
            self._stop()
            # no buffers: a forked child must not send a copy of what the parent was writing
            self._process = subprocess.Popen([self.program], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0,
                                             start_new_session=True)  # so that _kill reaches what a wrapper script started
        return self._process

    def _exchange(self, p, line, end):
        late = threading.Event()
        timer = threading.Timer(max(0, end - time.monotonic()), lambda: (late.set(), _kill(p)))
        timer.daemon = True
        timer.start()
        try:
            rest, parts = memoryview(line), []
            while rest: rest = rest[p.stdin.write(rest):]
            while not parts or not parts[-1].endswith(b"\n"):
                parts.append(p.stdout.read(1 << 16))
                if not parts[-1]: raise OSError(f"the program stopped (exit code {p.wait()})")
        except OSError:
            if not late.is_set(): raise
        finally:
            timer.cancel(); timer.join()
        if late.is_set(): raise OSError(f"no answer within {self.timeout} s")
        return b"".join(parts)

    def _stop(self):
        p, self._process = self._process, None
        if p is None: return
        _kill(p); p.wait()
        p.stdin.close(); p.stdout.close()


def _kill(p):
    if p.poll() is not None: return
    try: os.killpg(p.pid, signal.SIGKILL)
    except (AttributeError, OSError): p.kill()


def _no_floats(x):
    if isinstance(x, float): raise TypeError(f"{x!r} is not a whole number: rounding would change the question")
    for y in x.values() if isinstance(x, dict) else x if isinstance(x, (list, tuple)) else (): _no_floats(y)
