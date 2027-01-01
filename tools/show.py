#!/usr/bin/env python3
"""What `mil` shows a person: runs `mil <command>` with its full output, saves that in <app>/.lake/mil/, and shows the steps,
the graphics and the verdict.

    show.py <mil> <command> …        (`mil` starts it when it writes to a terminal, or with `mil --short`)

It decides nothing. Whether something passed is the exit code of `mil`, and that is this program's exit code too. Warnings,
notes and everything about a failure are shown; what is left out is in the saved file. `mil --verbose` leaves this out."""
import datetime, json, os, queue, re, shutil, signal, subprocess, sys, textwrap, threading, time

STEPS = {  # what `mil` calls a step, and what it means
    "spec gates": "The rule is well formed", "spec critic": "The rule's own examples hold", "oracle": "The oracle is the one mil writes",
    "trust manifest rules": "TRUST.md covers every requirement", "comparator": "The design is proven to keep the contract",
    "comparator (--paranoid)": "The design is proven to keep the contract", "verified-code audit": "The proof rests on nothing unproven",
    "trust manifest and shell wiring": "TRUST.md names real proofs", "native parts (tested against the spec, not proven)": "The C++ matches the rule (tested)",
    "native": "The C++ matches the rule (tested)", "answers": "The program gives the right answers", "memory": "The whole program, with memory checks", "measure": "Old and new, measured in turn",
    "again": "Measured again, to rule out luck", "the program and its goal (measured, not proven)": "The program meets its goal (measured)",
    "self-test (Stage 5)": "The program agrees with the model (tested)", "bridge (tested against the spec, not proven)": "The bridge agrees with the rule (tested)"}
FIRST = {"judge": "The design is proven to keep the contract", "doctor": None}
ESCAPES = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]|[\x00-\x08\x0b-\x1f\x7f-\x9f]")
SPIN = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"
LOGS = 20  # so many are kept


class Screen:
    def __init__(self, out):
        self.out, self.live = out, out.isatty() and os.environ.get("TERM") != "dumb"
        self.color = self.live and not os.environ.get("NO_COLOR")
        locale = next((v for v in map(os.environ.get, ("LC_ALL", "LC_CTYPE", "LANG")) if v), "")  # (Python writes UTF-8 for these two all the same)
        try: "✓█░╭⠋".encode(out.encoding or "ascii"); self.fancy = locale not in ("C", "POSIX")
        except (UnicodeError, LookupError): self.fancy = False
        self.width = max(40, min(100, shutil.get_terminal_size((100, 24)).columns - 1)); self.shown = False

    def paint(self, s, *how):
        codes = {"green": "32", "red": "31", "yellow": "33", "cyan": "36", "bold": "1", "dim": "2"}
        return f"\x1b[{';'.join(codes[h] for h in how)}m{s}\x1b[0m" if self.color and how else s

    def plain(self, s):
        return s if self.fancy else s.translate(str.maketrans("✓✗•█░╭╮╰╯─│…", "+x*#.++++-|~")).encode("ascii", "replace").decode()

    def line(self, s=""):
        self.wipe(); print(self.plain(s), file=self.out, flush=True)

    def wipe(self):
        if self.shown: self.out.write("\r\x1b[K"); self.shown = False

    def status(self, s):
        if self.live: self.wipe(); self.out.write(self.plain(s)); self.out.flush(); self.shown = True


def bar(share, width):
    full = max(0, min(width, round(share * width)))
    if share > 0: full = max(1, full)
    if share < 1: full = min(width - 1, full)
    return "█" * full + "░" * (width - full)


def seconds(s): return f"{s:.0f} s" if s >= 10 else f"{s:.1f} s"


class Show:
    def __init__(self, screen, args, app):
        self.s, self.args, self.command, self.app = screen, args, args[0], app
        self.step, self.since, self.progress = None, time.monotonic(), None
        self.notices, self.recent, self.last, self.tested, self.missed = [], [], [], [], {}
        self.verdict, self.start, self.change, self.after = None, None, None, None
        try: j = json.load(open(os.path.join(app, "mil.json"), encoding="utf-8")); self.open = {f for f in j.get("hole_files", []) if isinstance(f, str)}
        except (OSError, ValueError, AttributeError): self.open = set()
        try: self.better = json.load(open(os.path.join(app, "goal.json"), encoding="utf-8"))["measure"]["better"]
        except (OSError, ValueError, KeyError, TypeError): self.better = None

    # ------------------------------------------------------------ steps

    def begin(self, name):
        name = STEPS.get(name, name)
        if name == self.step: return
        self.end(True); self.step, self.since, self.progress, self.recent = name, time.monotonic(), None, []

    def end(self, good):
        if not self.step: return
        mark = self.s.paint("✓", "green") if good else self.s.paint("✗", "red")
        took = seconds(time.monotonic() - self.since); room = self.s.width - 6 - len(took)
        self.s.line(f"  {mark} {self.step[:room]:<{room}} {self.s.paint(took, 'dim')}"); self.step = None

    def tick(self, n):
        if not self.step: return
        text, more, took = self.step, "", seconds(time.monotonic() - self.since)
        if self.progress:
            what, k, of = self.progress
            count = f" {k}/{of}" if of else ""; room = self.s.width - 9 - len(text) - len(count) - len(took)
            more = (f" {bar(k / of, min(20, room))}" if of and room >= 5 else "") + count + (f" {what}" if what else "")
        self.s.status(f"  {self.s.paint(SPIN[n % len(SPIN)] if self.s.fancy else '-/|'[n % 3], 'cyan')} " + f"{text}{more}"[:self.s.width - 8 - len(took)] + f"  {self.s.paint(took, 'dim')}")

    # ------------------------------------------------------------ lines

    def expected(self, l):
        """The blanks of the contract: the design and its proof are left open there on purpose, and `mil` checks that."""
        m = re.match(r"warning: (\S+?):\d+:\d+: declaration uses `sorry`$", l)
        return bool(m) and any(m[1] == f or m[1].endswith("/" + f) for f in self.open)

    def read(self, l):
        if m := re.match(r"@mil step (\S+)$", l): return self.begin(m[1])
        if m := re.match(r"@mil at (\d+) (\d+) ?(.*)$", l): self.progress = m[3], int(m[1]), int(m[2]); return
        if m := re.match(r"== (.+)$", l): return self.begin(m[1])
        if l.strip(): self.recent = (self.recent + [l])[-400:]
        if self.after is not None: self.after.append(l)  # (what belongs to a verdict of several lines)
        if self.expected(l): return
        if m := re.match(r"idea (\d+) KEPT: (.*)", l): self.verdict = "good", f"KEPT  idea {m[1]}", "Still right, and better in two separate series. This is the version to beat now."; self.compared(m[2])
        elif m := re.match(r"idea (\d+) REJECTED(.*?): (.*)", l): self.verdict = "bad", f"REJECTED  idea {m[1]}{m[2]}", re.sub(r"^mil native: FAILED \(seed \d+\): ", "", m[3]); self.after = []
        elif m := re.match(r"idea (\d+): ([a-z ]+): (.*)", l):
            self.verdict = "good" if m[2] in ("start", "correction") else "neutral", f"{m[2].upper()}  idea {m[1]}", m[3]; self.compared(m[3])
        elif m := re.match(r"(better|worse|unclear|small|none): (.*)", l):
            self.verdict = "good" if m[1] == "better" else "neutral", {"none": "NO CLEAR DIFFERENCE", "small": "SMALL GAIN"}.get(m[1], m[1].upper()), "" if m[1] in ("better", "worse") else m[2]; self.compared(m[2])
        elif m := re.match(r"version (\w+) is the one to beat$", l): self.verdict = "good", "START", f"Version {m[1]} is the one to beat"
        elif l.startswith("nothing changed in native/"): self.verdict = "neutral", "NOTHING TO COMPARE", l
        elif m := re.match(r"all answers right; (\S+) (\S+) (.*)", l): self.start = m.groups()
        elif m := re.match(r"(AUDIT PASSED|CHECK PASSED|ACCEPTED)(.*)", l):
            # signed, and checked against the id that the user kept: anything less is no release
            sure = m[1] != "AUDIT PASSED" or ("the signed-off id)" in l and "NOT CHECKED" not in l)
            if m[1] != "ACCEPTED" or self.command == "judge": self.verdict = "good" if sure else "neutral", m[1], m[2].strip(" :")
        elif m := re.match(r"  not noticed: (.*)", l): self.missed.setdefault(None, []).append(m[1])
        elif m := re.match(r"(\w+): \d+ of \d+ planted bugs noticed", l): self.missed[m[1]] = self.missed.pop(None, [])
        elif re.match(r"(proven|tested, not proven|measured, not proven): ", l):
            if l not in self.tested: self.tested.append(l)
        elif re.search(r"\b(WARNING|NOTE|NOT SIGNED|NOT CHECKED)\b", l) or re.match(r"(warning|error): ", l):
            if l not in self.notices: self.notices.append(l)

    def compared(self, text):
        m = re.match(r"(?:the first series won, the second did not: )?(\S+) (\S+) to (\S+): ([-+][\d.]+)% \(99% interval ([-+][\d.]+)% to ([-+][\d.]+)%\)", text)
        if m: self.change = m.groups()

    # ------------------------------------------------------------ the end

    def wrapped(self, text, first, rest=None, *how):
        for l in textwrap.wrap(text, self.s.width - len(ESCAPES.sub("", first)), break_long_words=True, break_on_hyphens=False) or [""]:
            self.s.line(first + self.s.paint(l, *how)); first = first if rest is None else rest

    def graphs(self):
        s = self.s
        proven = [l for l in self.tested if l.startswith("proven: ")]
        tested = [l for l in self.tested if l.startswith("tested, ")]
        measured = [l for l in self.tested if l.startswith("measured, ")]
        if self.tested: s.line()
        for l in proven: self.wrapped(re.sub(r" \(module \S+\)$", "", l[8:]), f"  {s.paint('proven  ', 'green', 'bold')}  ", " " * 12)
        for l in tested:
            m = re.match(r"tested, not proven: (\w+) is (\S+?)(?:, a step of the design in \S+)? \(module .*?\): (\d+) inputs(.*?), (\d+) of (\d+) planted bugs noticed", l)
            tag = f"  {s.paint('tested  ', 'cyan', 'bold')}  "
            if not m: self.wrapped(l[20:], tag, " " * 12); continue
            name, rule, inputs, more, k, n = m.groups(); k, n = int(k), int(n)
            longer = re.search(r"on (\d+) longer ones \(up to (\d+) elements\)", more)
            self.wrapped(f"{name} against {rule}: {int(inputs):,} inputs" + (f", and {longer[1]} longer ones, up to {int(longer[2]):,} elements" if longer else ""), tag, " " * 12)
            s.line(" " * 12 + f"planted bugs noticed  {s.paint(bar(k / n, max(6, min(20, s.width - 46))), 'green' if k == n else 'yellow')}  {k} of {n}")
            for x in self.missed.get(name, [])[:3]: s.line(" " * 12 + s.paint(f"not noticed: {x}"[:s.width - 12], "dim"))
            if len(self.missed.get(name, [])) > 3: s.line(" " * 12 + s.paint(f"and {len(self.missed[name]) - 3} more, in the full output", "dim"))
            for part in ("not tied to a design", "no step of the design matched", "the design was too slow for longer ones"):
                if part in more: s.line(" " * 12 + s.paint(part, "yellow"))
            if c := re.search(r"only where \S+ holds", more): s.line(" " * 12 + s.paint(c[0], "yellow"))
            if c := re.search(r"(\w+) uses the code that both share \((.*?), with (\d+) of the (\d+) noticed bugs", l):
                few = 2 * int(c[3]) < int(c[4])
                self.wrapped(f"{c[1]} uses it: {c[3]} of the {c[4]} noticed bugs are in code that both share ({c[2]})", " " * 12, None, "yellow" if few else "dim")
        for l in measured: self.wrapped(l[22:], f"  {s.paint('measured', 'yellow', 'bold')}  ", " " * 12)
        if self.start and not self.change:
            s.line(); s.line(f"  {self.start[0]}  {s.paint(self.start[1], 'bold')}  {s.paint(self.start[2], 'dim')}")
        if self.change:
            name, a, b, mid, lo, hi = self.change
            try: x, y = float(a), float(b)
            except ValueError: return
            s.line(); s.line(f"  {s.paint(name, 'bold')}" + (s.paint(f"  ({self.better} is better)", "dim") if self.better else ""))
            wide = max(10, min(48, s.width - 32)); top = max(x, y)
            good = (y < x) == (self.better != "higher")
            sure = float(lo) * float(hi) > 0
            color = "yellow" if not sure else "green" if good else "red"
            for label, v, text, how in (("before", x, a, "dim"), ("after", y, b, color)):
                full = max(1, round(wide * v / top)) if top else 1
                s.line(f"    {label:<6}  {s.paint('█' * full, how)}{' ' * (wide - full)}  {text}" + (f"  {s.paint(mid + '%', how, 'bold')}" if label == "after" else ""))
            s.line("    " + s.paint(f"99% interval of the change: {lo}% to {hi}%", "dim"))

    def ideas(self):
        """The log so far, with what is left of the cost after each idea that was kept."""
        try: rows = [[c.strip() for c in l.strip().strip("|").split("|")] for l in open(os.path.join(self.app, "IMPROVEMENTS.md"), encoding="utf-8") if re.match(r"\| \d+ \|", l)]
        except OSError: return
        s, rows = self.s, [r for r in rows if len(r) >= 5]
        if len(rows) < 2: return
        s.line(); s.line("  " + s.paint("Ideas so far", "bold"))
        if len(rows) > 8: s.line("    " + s.paint(f"({len(rows) - 8} earlier ones are in IMPROVEMENTS.md)", "dim"))
        for r in rows[-8:]:
            mark, how = {"start": ("•", "cyan"), "kept": ("✓", "green"), "correction": ("•", "cyan"), "rejected": ("✗", "red")}.get(r[3], ("•", "yellow"))
            m = re.search(r": ([-+][\d.]+%) \(99%", ESCAPES.sub("", r[4])); idea = ESCAPES.sub("", r[2]); room = s.width - 34
            idea = idea if len(idea) <= room else idea[:room - 1] + "…"
            s.line(f"    {s.paint(mark, how)} {r[0]:>2}  {idea:<{room}} {s.paint(f'{r[3]:<12}', how)} {m[1] if m else '':>8}")

    def box(self, kind, title, text):
        s, how = self.s, {"good": "green", "bad": "red", "neutral": "yellow"}[kind]
        inner = s.width - 6; ls = textwrap.wrap(text, inner, break_on_hyphens=False) if text else []
        s.line(); s.line("  " + s.paint("╭" + "─" * (inner + 2) + "╮", how))
        s.line("  " + s.paint("│", how) + " " + s.paint(f"{title[:inner]:<{inner}}", how, "bold") + " " + s.paint("│", how))
        for l in ls: s.line("  " + s.paint("│", how) + f" {l:<{inner}} " + s.paint("│", how))
        s.line("  " + s.paint("╰" + "─" * (inner + 2) + "╯", how))

    def finish(self, code, log):
        s = self.s; v = self.verdict
        # `mil` ends with 1 for an idea that did not help, too: that is an answer, not a failure
        if code != 0 and not (v and (v[0] == "bad" or v[0] == "neutral" and self.command in ("improve", "bench"))): v = None
        self.end(code == 0 or bool(v) and v[0] == "neutral")
        if code == 0 or v and v[0] == "neutral": self.graphs()
        if v: self.box(*v)
        elif code == 0: self.box("good", "THE C++ MATCHES (tested, not proven)" if self.command == "native" else "DONE", "")
        else: self.box("bad", f"FAILED: mil {self.command}", "")
        if code != 0 and (not v or v[0] == "bad"):
            said = [l for l in (self.after if v else self.recent) if l.strip() and not self.expected(l) and not re.match(r"(ℹ|✔|trace: |Build completed|\S+: OK)", l)]
            if v is None:  # from the first line that says what is wrong
                at = next((i for i, l in enumerate(said) if re.search(r"\b(error|FAILED|FAIL|REJECTED)\b", l)), max(0, len(said) - 12)); said = said[at:]
            for l in said[:24]: s.line("    " + (l if len(l) <= 600 else l[:600] + "…"))
            if len(said) > 24:
                s.line("    " + s.paint(f"… {len(said) - 24} more lines", "dim"))
                for l in said[-2:]: s.line("    " + l[:600])
        if self.command == "improve" and v: self.ideas()
        shown = [n for n in self.notices if not (code != 0 and v is None and n in self.recent)]
        if shown:
            s.line()
            for n in shown[:12]: self.wrapped(n, "  " + s.paint("!", "yellow", "bold") + " ", "    ")
            if len(shown) > 12: s.line("    " + s.paint(f"and {len(shown) - 12} more, in the full output", "dim"))
        s.line()
        if log: s.line("  " + s.paint(f"Full output: {log}", "dim"))


def save_to(app, command):
    """A new file for the full output, in the app's `.lake`, which no repository keeps. Never through a link."""
    if not os.path.isfile(os.path.join(app, "mil.json")): return None, None
    try:
        d = app
        for part in (".lake", "mil"):
            d = os.path.join(d, part)
            if os.path.islink(d): return None, None
            os.makedirs(d, exist_ok=True)
        old = sorted(f for f in os.listdir(d) if re.fullmatch(r"\d{8}-\d{6}-\d+-[a-z-]+\.log", f))
        for f in old[:max(0, len(old) - LOGS + 1)]: os.remove(os.path.join(d, f))
        f = os.path.join(d, f"{datetime.datetime.now():%Y%m%d-%H%M%S}-{os.getpid()}-{command}.log")
        return f, os.fdopen(os.open(f, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o644), "w", encoding="utf-8")
    except OSError: return None, None


def doctor(screen, lines):
    for l in lines:
        m = re.match(r"(PASS|WARN|FAIL)  (.*)", l); how = {"PASS": ("✓", "green"), "WARN": ("!", "yellow"), "FAIL": ("✗", "red")}
        if m: screen.line(f"  {screen.paint(how[m[1]][0], how[m[1]][1], 'bold')} {m[1]}  {m[2]}")
        elif l.startswith("doctor: "): screen.line(); screen.line("  " + screen.paint(l, "green" if l == "doctor: ready" else "red", "bold"))
        else: screen.line(l)


def main():
    mil, args = sys.argv[1], sys.argv[2:]
    screen, command = Screen(sys.stdout), args[0]
    config = next((a for a in args[1:] if a.endswith(("mil.json", "native.json"))), "mil.json")
    app = os.path.dirname(os.path.abspath(config))
    if config.endswith("native.json"): app = os.path.dirname(app)
    child = subprocess.Popen([mil, *args], env={**os.environ, "MIL_OUTPUT": "full", "MIL_PROGRESS": "1"}, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    signal.signal(signal.SIGINT, lambda *_: None)  # (Ctrl-C reaches `mil` too: it stops, and then this does)
    lines = queue.Queue()
    def pump():
        for raw in child.stdout: lines.put(raw.decode("utf-8", "replace").rstrip("\r\n"))
        lines.put(None)
    threading.Thread(target=pump, daemon=True).start()
    if command == "doctor":
        doctor(screen, (ESCAPES.sub("", l) for l in iter(lines.get, None))); sys.exit(child.wait())
    name, log = save_to(app, command)
    show, n = Show(screen, args, app), 0
    idea = next((a for a in args[1:] if not a.startswith("--") and a != config), "") if command == "improve" else ""
    screen.line(); screen.line("  " + screen.paint(f"mil {command}", "bold") + f"  {os.path.basename(app)}" + (f"  “{ESCAPES.sub('', idea)}”" if idea and screen.fancy else f'  "{ESCAPES.sub("", idea)}"' if idea else "")); screen.line()
    if screen.live: screen.out.write("\x1b[?25l")
    try:
        show.begin(FIRST.get(command, "Getting ready"))
        while True:
            try: l = lines.get(timeout=0.1)
            except queue.Empty: n += 1; show.tick(n); continue
            if l is None: break
            if log and not l.startswith("@mil "): log.write(l + "\n"); log.flush()
            show.read(ESCAPES.sub("", l))
        code = child.wait()
        if code < 0: code = 128 - code
        if log: log.close()
        if code in (130, 143): show.end(False); screen.line(); screen.line("  stopped" + (f". Full output so far: {name}" if name else ""))
        else: show.finish(code, os.path.relpath(name) if name and not os.path.relpath(name).startswith("..") else name)
    finally:
        screen.wipe()
        if screen.live: screen.out.write("\x1b[?25h"); screen.out.flush()
    sys.exit(code)


if __name__ == "__main__": main()
