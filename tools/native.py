#!/usr/bin/env python3
"""tools/native.py: test the fast parts an app has in C or C++ against the Lean definitions they must match.

`native/native.json` lists the parts:

    {"parts": [{"name": "crc32c",                    the C function (C linkage)
                "matches": "App.Spec.crc32c",        a definition of the frozen spec
                "module": "App.Spec.Model",          where it is
                "sources": ["crc32c.c"],             in native/ (.c, or .cc/.cpp/.cxx for C++), with the headers they use
                "flags": ["-O3", "-msse4.2"],        how it ships; -O2 if left out (with a program.json: that file's)
                "args": ["u8[]", "u32"], "returns": "u32",
                "when": "App.Spec.ok",               optional: a condition of the frozen spec; only inputs that meet it count
                "capacity": [2, 16],                 for an array result: 2 * (elements passed) + 16 is enough room
                "design": "App.Spec.Impl.crc32c",    optional: the hole of the contract that the fast design fills, for longer inputs
                "cases": "cases.py",                 optional: `crc32c(rng)` gives one list of arguments
                "runs": 20000, "min_score": 0.7}]}

A part can also be one step of the design: `matches` is then a function of the implementation that the design uses, and
`"step_of": "crc32c"` names the part, with a `design`, that must use the same C code: put that in a header which both
have in their `sources`.

The types are u8 u16 u32 u64 i64 bool, and arrays of them. A pair of Lean is two arguments, and as a result an array of two; (a, b, c) is three. An array is passed as `const T *, size_t`. An array
result is written to `T *out, size_t capacity`, and the function returns how many elements it wrote.
`native/mil_native.h`, which this script writes, holds the prototypes.

For each part:
1. ask the Lean definition for the right answers to random inputs (many short ones, sizes around powers of two,
   extreme values, some that differ from the one before in one place, and arrays of 5,000, 20,000 and 70,000 elements
   if the definition can answer those in 20 seconds a size, also with numbers near the length beside them), and require the definition to be in a locked file and to
   rest on no `sorry`;
2. run the part on them, as it ships, at changing alignments and in memory that is used again, then again under the address and
   undefined-behavior sanitizers, with buffers of exactly the right size, in another order, and with other values in
   memory that nothing was written to (a wrong answer shows that the part reads it);
   with a `design`: check that the design gives the definition's answers to the same inputs, then let it answer what the
   definition is too slow for, up to arrays of 1,000,000 elements, and run the part on those too;
3. plant bugs (one operator, number or letter of a text changed) and count how many step 2 notices. Without that, passing would say
   little. A changed program that compiles to the same machine code is no bug and is not counted;
4. for a step: put the bugs that its test noticed into the part it belongs to. On every line of the code that both share, one
   of them must make that part wrong too. Else the part does not use the step, or not all of it, and is refused.

The harness and the oracle are written here, not by the app. What is shown is agreement on the inputs tried:
the part is tested, not proven, and the last line says how long the longest array was. Nothing here calls a part from two
threads at once. Everything of the app's runs in `bwrap`: no network, no home folder.

    python3 -I tools/native.py <app>/native/native.json [--seed N] [--part NAME] [--max-mutants N]
        [--timeout S] for one run of a part over all inputs
        [--app DIR]  the spec's package, if it is not the folder above native/
        [--audit]    refuse a native/mil_native.h that is not what this script writes, instead of writing it
"""
import argparse, concurrent.futures, json, os, random, re, shutil, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.realpath(__file__))
C_TYPE = {"u8": "uint8_t", "u16": "uint16_t", "u32": "uint32_t", "u64": "uint64_t", "i64": "int64_t", "bool": "bool"}
RANGE = {"u8": (0, 2**8 - 1), "u16": (0, 2**16 - 1), "u32": (0, 2**32 - 1), "u64": (0, 2**64 - 1),
         "i64": (-2**63, 2**63 - 1), "bool": (0, 1)}
FLAG = re.compile(r"-O[0-3s]|-O3|-std=[\w+]+|-m[\w.=+-]+|-funroll-loops|-ffast-math|-fno-[\w-]+|-D\w+(=\w+)?")
NAME = re.compile(r"[A-Za-z_]\w*")
LEAN = re.compile(r"[A-Za-z_][\w']*(\.[A-Za-z_][\w']*)*")
SOURCE, HEADER = (".c", ".cc", ".cpp", ".cxx"), (".h", ".hh", ".hpp", ".hxx", ".inc")
LARGE, LARGE_SECONDS = (5000, 20000, 70000), 20  # above a page of memory, a 14-bit and a 16-bit count
HUGE, HUGE_SECONDS = 10**6, 60  # for a proven design only; and what the part gets for all of those inputs together
SANITIZE = ["-O1", "-g", "-fsanitize=address,undefined", "-fno-sanitize-recover=all", "-ftrivial-auto-var-init=pattern"]


class Failed(Exception): pass
class Differs(Failed): """The part itself is wrong, or not tested well enough: not a mistake in how it was set up."""


def need(ok, why):
    if not ok: raise Failed(why)


# ---------------------------------------------------------------- the parts

def load(path):
    j = json.load(open(path, encoding="utf-8"))
    need(isinstance(j, dict) and set(j) == {"parts"} and isinstance(j["parts"], list) and j["parts"], "native.json: expected {\"parts\": [...]}")
    here, seen = os.path.dirname(os.path.abspath(path)), set()
    f = os.path.join(here, "program.json")
    shipped = json.load(open(f, encoding="utf-8")) if os.path.isfile(f) else None
    known = {"name", "matches", "module", "sources", "flags", "args", "returns", "when", "capacity", "cases", "runs", "min_score", "design", "step_of"}
    for p in j["parts"]:
        n = p.get("name", "?")
        need(set(p) <= known, f"{n}: unknown field {sorted(set(p) - known)}")
        for k in ("name", "matches", "module", "sources", "args", "returns"): need(k in p, f"{n}: `{k}` is missing")
        need(NAME.fullmatch(n) and n not in seen, f"{n}: not a C name, or used twice"); seen.add(n)
        for k in ("matches", "module", "when", "design"): need(k not in p or LEAN.fullmatch(p[k]), f"{n}: {k}: not a Lean name")
        need(p["args"], f"{n}: takes no arguments, so there is nothing to test")
        for t in p["args"] + [p["returns"]]: need(re.sub(r"\[\]$", "", t) in C_TYPE, f"{n}: unknown type {t}")
        need(p["sources"], f"{n}: no sources")
        for s in p["sources"] + ([p["cases"]] if "cases" in p else []):
            f = os.path.join(here, s)
            need(re.fullmatch(r"[\w.-]+", s) and os.path.isfile(f) and not os.path.islink(f), f"{n}: {s} is not a file in native/")
        for s in p["sources"]: need(s.endswith(SOURCE + HEADER), f"{n}: {s}: expected {', '.join(SOURCE)} (or a header they use: {', '.join(HEADER)})")
        if shipped:  # the parts of a program are tested as they ship in it
            need("flags" not in p, f"{n}: `flags` belong in program.json, which builds this part")
            need("step_of" in p or set(compiled(p)) <= set(shipped["sources"]), f"{n}: program.json does not build {compiled(p)}")
            p["flags"] = shipped.get("flags", ["-O2"])
        for f in p.setdefault("flags", ["-O2"]): need(FLAG.fullmatch(f), f"{n}: flag {f} is not allowed")
        if p["returns"].endswith("[]"):
            c = p.get("capacity")
            need(isinstance(c, list) and len(c) == 2 and all(type(x) is int and 0 <= x <= 10**6 for x in c), f"{n}: an array result needs `capacity`: [per element passed, plus]")
        need(1000 <= p.setdefault("runs", 20000) <= 10**6, f"{n}: runs: expected 1000 to 1000000")
        need(0.5 <= p.setdefault("min_score", 0.7) <= 1, f"{n}: min_score: expected 0.5 to 1")
    whole = {p["name"]: p for p in j["parts"] if "design" in p}
    for p in j["parts"]:
        if "step_of" not in p: continue
        need(p["step_of"] in whole and "design" not in p, f"{p['name']}: step_of: expected the name of another part, one with a `design`")
        need(set(p["sources"]) & set(whole[p["step_of"]]["sources"]), f"{p['name']}: it shares no file with {p['step_of']}. Put the step in a header that both have in their `sources`")
        p["rule"] = whole[p["step_of"]]["matches"]
        need("when" not in p, f"{p['name']}: a step has no `when`: nobody signed the condition, and it could leave out exactly the inputs that are answered wrongly")
        p["design"] = whole[p["step_of"]]["design"]; whole[p["step_of"]].setdefault("steps", []).append(p["name"])
    return here, sorted(j["parts"], key=lambda p: "step_of" in p)  # (a step is tested after the part that uses it)


def compiled(p): return [s for s in p["sources"] if not s.endswith(HEADER)]


def prototype(p):
    out = []
    for t in p["args"]: out += [f"const {C_TYPE[t[:-2]]} *", "size_t"] if t.endswith("[]") else [C_TYPE[t]]
    r = p["returns"]
    if r.endswith("[]"): out += [f"{C_TYPE[r[:-2]]} *", "size_t"]
    return f"{'size_t' if r.endswith('[]') else C_TYPE[r]} {p['name']}({', '.join(out)});"


def header(parts):
    return ("/* Written by `mil native` from native.json. Do not edit. */\n#ifndef MIL_NATIVE_H\n#define MIL_NATIVE_H\n"
            "#include <stdbool.h>\n#include <stddef.h>\n#include <stdint.h>\n#ifdef __cplusplus\nextern \"C\" {\n#endif\n"
            + "".join(f"/* {p['matches']} */\n{prototype(p)}\n" for p in parts) + "#ifdef __cplusplus\n}\n#endif\n#endif\n")


# ---------------------------------------------------------------- the harness: one line of arguments in, one answer out

def harness(p):
    decl, read, call, check, free = [], [], [], [], []
    for i, t in enumerate(p["args"]):
        if t.endswith("[]"):
            c = C_TYPE[t[:-2]]
            read.append(f"    size_t n{i}; char *m{i}, *k{i}; {c} *a{i} = 0;\n"
                        f"    {{ char *s = p + 1; n{i} = 0; if (*s != ']') {{ n{i} = 1; for (char *q = s; *q != ']'; q++) n{i} += *q == ','; }}\n"
                        f"      size_t shift = SHIFT(round / 4 * {i + 1} + {i}) * sizeof({c}); static struct room r{i}; m{i} = TAKE(r{i}, n{i} * sizeof({c}) + shift); k{i} = malloc(n{i} * sizeof({c}) + 1);\n"
                        f"      a{i} = ({c} *)(m{i} + shift);\n"
                        f"      for (size_t j = 0; j < n{i}; j++) {{ a{i}[j] = ({c})NUM_{t[:-2]}(s, &s); s++; }}\n"
                        f"      if (n{i}) memcpy(k{i}, a{i}, n{i} * sizeof({c})); p = strchr(p, ']') + 1; if (*p == ' ') p++; }}\n")
            call += [f"a{i}", f"n{i}"]; total = f"n{i}"; decl.append(total)
            check.append(f"    if (n{i} && memcmp(k{i}, a{i}, n{i} * sizeof({c}))) {{ puts(\"changed-its-input\"); fflush(stdout); return 3; }}\n")
            free.append(f"    GIVE(m{i}); free(k{i});\n")
        else:
            read.append(f"    {C_TYPE[t]} a{i} = ({C_TYPE[t]})NUM_{t}(p, &p); if (*p == ' ') p++;\n"); call.append(f"a{i}")
    r = p["returns"]
    fmt = lambda t, x: f'printf("%" PRId64, (int64_t){x})' if t == "i64" else f'printf("%" PRIu64, (uint64_t){x})'
    if r.endswith("[]"):
        c, (per, plus) = C_TYPE[r[:-2]], p["capacity"]
        body = (f"    size_t cap = {per} * ({' + '.join(decl) or '0'}) + {plus}; {c} *out = malloc(cap * sizeof({c}) + !cap);\n"
                f"    size_t n = {p['name']}({', '.join(call + ['out', 'cap'])});\n"
                f"    if (n > cap) {{ puts(\"wrote-too-much\"); fflush(stdout); return 3; }}\n" + "".join(check) +
                f"    putchar('['); for (size_t j = 0; j < n; j++) {{ if (j) putchar(','); {fmt(r[:-2], 'out[j]')}; }} putchar(']'); free(out);\n")
    else:
        body = f"    {C_TYPE[r]} out = {p['name']}({', '.join(call)});\n" + "".join(check) + f"    {fmt(r, 'out')};\n"
    nums = "".join(f"#define NUM_{t}(s, e) {'strtoll' if t == 'i64' else 'strtoull'}(s, e, 10)\n" for t in C_TYPE)
    return ("#define _GNU_SOURCE\n#include <inttypes.h>\n#include <stdio.h>\n#include <stdlib.h>\n#include <string.h>\n#include \"mil_native.h\"\n" + nums +
            "struct room { char *at; size_t size; };\n"
            # with memory checks: a new place of exactly the right size. As it ships: the same place for one input after
            # another, as a caller's own buffer would be, so that a part must not take an old address for old contents
            "#ifdef EXACT\n#define SHIFT(x) 0\n#define TAKE(r, n) ((void)(r), malloc(n))\n#define GIVE(m) free(m)\n#else\n#define SHIFT(x) ((x) % 16)\n"
            "static char *take(struct room *r, size_t n) { if (!r->at || n > r->size) { free(r->at); r->size = 2 * n + 4096; r->at = malloc(r->size); } return r->at; }\n"
            "#define TAKE(r, n) take(&(r), n)\n#define GIVE(m) ((void)(m))\n#endif\n"
            "int main(void) {\n  char *line = 0; size_t room = 0; size_t round = 0;\n  while (getline(&line, &room, stdin) > 0) {\n    char *p = line; round++;\n"
            + "".join(read) + body + "    putchar('\\n'); fflush(stdout);\n" + "".join(free) + "  }\n  free(line);\n  return 0;\n}\n")


# ---------------------------------------------------------------- the sandbox and the compiler

def boxed(cmd, work, writable=False, stdin=None, timeout=None, fds=(), env=()):
    box = ["bwrap", "--ro-bind", "/usr", "/usr", "--ro-bind", "/etc", "/etc", "--symlink", "usr/bin", "/bin", "--symlink", "usr/lib", "/lib",
           "--symlink", "usr/lib64", "/lib64", "--dev", "/dev", "--proc", "/proc", "--tmpfs", "/tmp",
           "--bind" if writable else "--ro-bind", work, "/work", "--chdir", "/work", "--unshare-all", "--die-with-parent", "--new-session", "--clearenv",
           "--setenv", "PATH", "/usr/bin", "--setenv", "ASAN_OPTIONS", "detect_leaks=0:allocator_may_return_null=1", *(x for k, v in env for x in ("--setenv", k, v))]
    # (output goes to files: a broken part may print without end)
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        try:
            code = subprocess.run(["prlimit", "--fsize=1000000000", "--"] + box + cmd, stdin=stdin or subprocess.DEVNULL, stdout=out, stderr=err, timeout=timeout, pass_fds=fds).returncode
        except subprocess.TimeoutExpired: code = None
        out.seek(0); err.seek(0)
        return code, out.read(10**9).decode("utf-8", "replace"), err.read(20000).decode("utf-8", "replace")


def build(p, texts, work, sanitized):
    """Compile the harness with the part. Returns the program, or None and the compiler's words; and the objects' bytes."""
    kind = "exact" if sanitized else "fast"
    d = os.path.join(work, kind); shutil.rmtree(d, ignore_errors=True); os.makedirs(d)
    objs = []
    for s, text in list(texts.items()):
        open(os.path.join(d, s), "w", encoding="utf-8").write(text)
    open(os.path.join(d, "mil_native.h"), "w").write(p["header"]); open(os.path.join(d, "mil_harness.c"), "w").write(harness(p))
    flags = p["flags"] + (SANITIZE if sanitized else [])
    cxx = any(not s.endswith(".c") for s in compiled(p))
    for s in compiled(p) + ["mil_harness.c"]:
        mine = s == "mil_harness.c"
        cc = "gcc" if s.endswith(".c") else "g++"
        # the prototype is seen by the part too, so that a function of another type does not compile
        code, _, err = boxed([cc, "-c", *([*(["-O1", "-DEXACT", "-fsanitize=address"] if sanitized else ["-O1"])] if mine else [*flags, "-include", "mil_native.h"]), s, "-o", s + ".o"], d, True, timeout=120)
        if code != 0: return None, err, None
        objs.append(s + ".o")
    code, _, err = boxed(["g++" if cxx else "gcc", *(["-fsanitize=address,undefined"] if sanitized else []), *objs, "-o", "part"], d, True, timeout=120)
    if code != 0: return None, err, None
    same = [open(os.path.join(d, o), "rb").read() for o in objs[:-1]]
    run = os.path.join(work, kind + "-run"); shutil.rmtree(run, ignore_errors=True); os.makedirs(run)
    shutil.copy2(os.path.join(d, "part"), run)  # it runs without sight of its source or anything else
    return run, "", same


def disagreement(run, lines, want, timeout):
    """The first input on which the program does not give the wanted answer, or None."""
    with tempfile.TemporaryFile() as f:
        f.write(("\n".join(lines) + "\n").encode()); f.seek(0)
        code, out, err = boxed(["/work/part"], run, stdin=f, timeout=timeout)
    got = out.split("\n")
    if got and got[-1] == "": got.pop()
    for i, w in enumerate(want):
        if i >= len(got):
            why = "took too long" if code is None else next((l.strip() for l in err.split("\n") if "ERROR" in l or "runtime error" in l), f"stopped with exit code {code}")
            return i, why
        if got[i] != w: return i, f"answered {short(got[i])}"
    if code != 0: return len(want) - 1, "took too long" if code is None else f"exit code {code} after the last answer. {err[:300]}"
    if len(got) != len(want): return len(want) - 1, f"printed {len(got) - len(want)} lines too many"
    return None


def progress(*what):
    """For `tools/show.py`, which asks for it: which step this is, or how far it is."""
    if os.environ.get("MIL_PROGRESS"): print("@mil", *what, flush=True)


def short(s, most=200): return s if len(s) <= most else f"{s[:most - 60]}… ({len(s)} characters)"


# ---------------------------------------------------------------- inputs

def number(rng, t):
    lo, hi = RANGE[t]
    k = rng.random()
    if k < 0.3: return rng.choice([lo, hi, 0, 1, min(hi, max(lo, hi // 2)), hi - 1 if hi > 1 else 0])
    if k < 0.5: return rng.randint(max(lo, -20), min(hi, 20))
    if k < 0.8: return rng.randint(lo, hi)
    v = (1 << rng.randrange(0, hi.bit_length())) + rng.randint(-1, 1)
    return max(lo, min(hi, v))


def array(rng, t):
    k = rng.random()
    n = rng.randint(0, 40) if k < 0.75 else rng.choice([2**i + d for i in range(4, 9) for d in (-1, 0, 1)]) if k < 0.97 else rng.randint(300, 1500)
    if rng.random() < 0.7: return [rng.randint(*RANGE[t]) for _ in range(n)]
    few = [number(rng, t) for _ in range(rng.randint(1, 3))]  # few values, so that equal neighbors and runs occur
    return [rng.choice(few) for _ in range(n)]


def neighbor(rng, a, types):
    """The same arguments with one element or number changed: a part that remembers its last input may not notice."""
    a = [list(x) if isinstance(x, (list, tuple, bytes)) else x for x in a]; i = rng.randrange(len(a)); t = types[i]
    if not t.endswith("[]"): a[i] = number(rng, t)
    elif a[i]: a[i][rng.randrange(len(a[i]))] = number(rng, t[:-2])
    return a


def large(rng, types, n):
    """Arrays of about `n` elements: one value everywhere (counters run over), few values, random and ascending ones."""
    out = []
    for kind in ("ones", "largest", "few", "random", "ascending"):
        pick = [{"ones": 1, "largest": 2**64}.get(kind, rng.randrange(256)) for _ in range(1 if kind in ("ones", "largest") else 3)]
        def value(t): return min(rng.choice(pick), RANGE[t][1])
        def arr(t):
            size = n + rng.randint(0, 16)
            if kind in ("random", "ascending"): l = [rng.randint(*RANGE[t]) for _ in range(size)]; return sorted(l) if kind == "ascending" else l
            return [value(t) for _ in range(size)]
        out.append([arr(t[:-2]) if t.endswith("[]") else value(t) if kind != "random" else number(rng, t) for t in types])
    return out


def near(rng, types, n):
    """The same for functions that take numbers beside their arrays, such as a window or a position: numbers just below the
    length and anywhere below it. (Those in `large` are nearly all tiny or huge, so a 16-bit copy of one was not noticed.)"""
    if not any(t.endswith("[]") for t in types) or all(t.endswith("[]") or t == "bool" for t in types): return []
    out = []
    for least in (-4, -n // 2, -n):
        size = n + rng.randint(0, 16); least += size
        out.append([[rng.randint(*RANGE[t[:-2]]) for _ in range(size)] if t.endswith("[]") else rng.randint(0, 1) if t == "bool" else min(rng.randint(least, size - 1), RANGE[t][1]) for t in types])
    return out


def longest(line): return max((0 if w == "[]" else w.count(",") + 1 for w in line.split(" ") if w[0] == "["), default=0)


def wire(v): return "[" + ",".join(str(int(x)) for x in v) + "]" if isinstance(v, (list, tuple, bytes)) else str(int(v))


def fits(v, t):
    if t.endswith("[]"): return isinstance(v, (list, tuple, bytes)) and all(fits(x, t[:-2]) for x in v)
    return isinstance(v, int) and RANGE[t][0] <= v <= RANGE[t][1]


GEN = """import importlib.util, json, random, sys
spec = importlib.util.spec_from_file_location("cases", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
rng = random.Random(int(sys.argv[3])); f = getattr(m, sys.argv[2])
for _ in range(int(sys.argv[4])): print(json.dumps([list(a) if isinstance(a, (bytes, tuple)) else a for a in f(rng)]))
"""


def inputs(p, here, seed, tmp):
    rng = random.Random(seed)
    own = []
    if "cases" in p:  # the app's generator, for inputs that random numbers do not reach
        d = tempfile.mkdtemp(dir=tmp); shutil.copy2(os.path.join(here, p["cases"]), d)
        code, out, err = boxed(["python3", "-I", "-c", GEN, p["cases"], p["name"], str(seed), str(p["runs"] // 2)], d, timeout=300)
        need(code == 0, f"{p['name']}: {p['cases']} failed: {err[-800:]}")
        own = [json.loads(l) for l in out.splitlines()]
        for a in own: need(isinstance(a, list) and len(a) == len(p["args"]) and all(map(fits, a, p["args"])), f"{p['name']}: {p['cases']} gave {short(str(a))}, which are not {p['args']}")
    def make():
        a = [array(rng, t[:-2]) if t.endswith("[]") else number(rng, t) for t in p["args"]]
        lists = [len(x) for x in a if isinstance(x, list)]; numbers = [i for i, t in enumerate(p["args"]) if not t.endswith("[]") and t != "bool"]
        if lists and numbers and rng.random() < 0.25:  # a number that has to do with the length
            i = rng.choice(numbers); a[i] = min(rng.randint(0, max(lists) + 1), RANGE[p["args"][i]][1])
        return a
    out = [[[] if t.endswith("[]") else 0 for t in p["args"]]]
    for i in range(p["runs"]):
        if i % 6 == 5: out.append(neighbor(rng, out[-1], p["args"]))
        else: out.append(own.pop() if own and (i % 2 or len(own) >= p["runs"] - i) else make())
    return [" ".join(map(wire, a)) for a in out]


def answers(p, here, app, seed, tmp):
    """The inputs that count, with Lean's answers: ([(input, answer)], how many were made, where the definition is, the sizes
    of array it was too slow for)."""
    lines = inputs(p, here, seed, tmp); where, ask = oracle(design(p, app), app, tmp, os.environ["MIL_DESIGN_BOX"]) if "step_of" in p else oracle(p, app, tmp)
    kept = [(l, w) for l, w in zip(lines, ask(lines)) if w != "-"]; left = []
    if any(t.endswith("[]") for t in p["args"]):
        rng = random.Random(seed + 1)
        for i, n in enumerate(LARGE):
            more = [" ".join(map(wire, a)) for a in large(rng, p["args"], n)]
            try: got = ask(more, LARGE_SECONDS)
            except (Failed, subprocess.TimeoutExpired):
                print(f"{p['name']}: NOTE: {p['matches']} is too slow, or too deep, for arrays of {n} elements, so {'the design must answer those' if 'design' in p else 'none that long were tried'}"); left = list(LARGE[i:]); break
            kept += [(l, w) for l, w in zip(more, got) if w != "-"]
        for n in LARGE:  # (asked apart from the others: a definition can be fast for a tiny number and too slow for these)
            more = [" ".join(map(wire, a)) for a in near(rng, p["args"], n)]
            if not more: break
            try: got = ask(more, LARGE_SECONDS)
            except (Failed, subprocess.TimeoutExpired):
                if "design" not in p: print(f"{p['name']}: NOTE: {p['matches']} is too slow, or too deep, for arrays of {n} elements with numbers near that length, so none of those were tried")
                break
            kept += [(l, w) for l, w in zip(more, got) if w != "-"]
    return kept, len(lines), where, left


def by_design(p, app, seed, tmp, kept, left):
    """What the definition is too slow for, answered by the proven design: ([(input, answer)], on how many inputs the two
    agree). They must agree wherever both have an answer."""
    d = p["design"]; ask = oracle(design(p, app), app, tmp, os.environ.get("MIL_DESIGN_BOX"))[1]
    def compare(pairs, seconds):
        for (l, w), g in zip(pairs, ask([l for l, _ in pairs], seconds)):
            need(g == w, f"{p['name']}: design: {d} is not {p['matches']}:\n  input:  {short(l)}\n  the definition: {short(w)}\n  the design:     {short(g)}")
        return len(pairs)
    usual = [x for x in kept if longest(x[0]) < LARGE[0]]
    try: same = compare(usual, 6 * LARGE_SECONDS)
    except subprocess.TimeoutExpired: raise Failed(f"{p['name']}: design: {d} needs more than {6 * LARGE_SECONDS} seconds for the {len(usual)} inputs that {p['matches']} has answered")
    out, rng = [], random.Random(seed + 2)
    if not any(t.endswith("[]") for t in p["args"]): return out, same
    slow = lambda n: print(f"{p['name']}: NOTE: the design {d} is too slow, or too deep, for arrays of {n} elements, so it answers none that long")
    for n in LARGE:
        there = [x for x in kept if n <= longest(x[0]) <= n + 16]
        if not there: continue
        try: ask([l for l, _ in there], LARGE_SECONDS)
        except (Failed, subprocess.TimeoutExpired): slow(n); return out, same
        same += compare(there, 2 * LARGE_SECONDS)
    for n in left + [HUGE]:
        more = [" ".join(map(wire, a)) for a in large(rng, p["args"], n)]
        try: got = ask(more, LARGE_SECONDS)
        except (Failed, subprocess.TimeoutExpired): slow(n); break
        out += [(l, w) for l, w in zip(more, got) if w != "-"]
    for n in (LARGE[-1], HUGE):
        more = [" ".join(map(wire, a)) for a in near(rng, p["args"], n)]
        if not more: break
        try: got = ask(more, LARGE_SECONDS)
        except (Failed, subprocess.TimeoutExpired): print(f"{p['name']}: NOTE: the design {d} is too slow, or too deep, for arrays of {n} elements with numbers near that length, so none of those were tried"); break
        out += [(l, w) for l, w in zip(more, got) if w != "-"]
    return out, same


def holes(app):
    f = os.path.join(app, "mil.json"); return json.load(open(f, encoding="utf-8")).get("holes", []) if os.path.isfile(f) else []


def design(p, app):
    """The same part, but asked of the solution, where the implementation fills the holes of the contract; or a step of it."""
    need(p["design"] in holes(app), f"{p['name']}: design: {p['design']} is not a hole of the contract. mil.json has: {', '.join(holes(app)) or 'none'}")
    need(os.environ.get("MIL_DESIGN_BOX"), f"{p['name']}: a part with a `design` is tested by `mil native`, `mil check` and `mil audit`, which build the design and give it a sandbox")
    solution = json.load(open(os.path.join(app, "mil.json"), encoding="utf-8"))["solution_module"]
    if "step_of" in p: return {**p, "imports": [solution]}
    return {**p, "matches": p["design"], "module": solution, "imports": [p["module"]]}


# ---------------------------------------------------------------- the oracle

def oracle(p, app, tmp, box=None):
    """Where the definition is, and a function from lines of arguments to its answers. What the implementation defines runs
    in `box`, the arguments of `bwrap` that `mil` made: it can read the app and write only to its own folder here."""
    d = tempfile.mkdtemp(dir=tmp)
    def script(name):
        s = open(os.path.join(HERE, name), encoding="utf-8").read().replace("import MODULE", "\n".join("import " + m for m in [p["module"], *p.get("imports", [])])).replace("MATCHES", p["matches"])
        f = os.path.join(d, name); open(f, "w", encoding="utf-8").write(s.replace("WHEN", f"some (Mil.Run.run {p['when']})" if "when" in p else "none").replace("CONDITION", p.get("when", p["matches"])).replace("USEDBY", p["design"] if "step_of" in p else p["matches"]).replace("RULE", p.get("rule", p["matches"])).replace("STEP", "true" if "step_of" in p else "false")); return f
    def ran(cmd, seconds, **more):
        if box: b = json.loads(box); cmd = ["bwrap", *b[:-3], "--bind", d, d, *b[-3:], *cmd]
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=seconds, **more)
        need("type class\n  Mil.Run" not in r.stdout, f"{p['name']}: {p['matches']} takes or gives something else than numbers, truth values, pairs of these and lists of numbers (a pair with a list in it cannot be a result), which C++ cannot be given here. Write that step of the design on numbers, and prove that it gives the same")
        need(r.returncode == 0, f"{p['name']}: the Lean definition gives no answers:\n{(r.stdout + r.stderr)[-2500:]}")
        return r.stdout
    lake = lambda *cmd, seconds=1500: ran([*([] if box else ["lake", "env"]), *cmd], seconds, cwd=app)
    said = lake("lean", script("native_check.lean"))
    where = re.search(r"^defined in: (\S+)$", said, re.M)[1]
    if "when" in p:  # a condition nobody signed could leave out exactly the inputs that are answered wrongly
        there = re.search(r"^condition in: (\S+)$", said, re.M)[1]
        need(there.replace(".", "/") + ".lean" in locked(app)[0], f"{p['name']}: `when`: {p['when']} is defined in {there}, which the sign-off does not cover. The condition must be one of the frozen spec's")
    # as a compiled program if the C code that Lake keeps of the spec's modules is there: many times faster
    dirs = lake("printenv", "LEAN_PATH").strip().split(":")
    code = [next((c for x in dirs for c in [os.path.join(x, "../../ir", m.replace(".", "/") + ".c")] if os.path.isfile(c)), None)
            for m in re.findall(r"^built from: (\S+)$", said, re.M)]
    src = script("native_oracle.lean")
    if None not in code: lake("lean", "--root=" + d, "-c", src + ".c", src); lake("leanc", "-O2", "-o", d + "/oracle", src + ".c", *code)
    def ask(lines, seconds=1500):
        files = [os.path.join(d, "in"), os.path.join(d, "out")]
        with open(files[0], "w") as o: o.write("\n".join(lines) + "\n")
        if None in code: lake("lean", "--run", src, *files, seconds=seconds)
        else: ran([d + "/oracle", *files], seconds)
        need(not os.path.islink(files[1]), f"{p['name']}: the oracle's answers are a link")
        out = open(files[1]).read().split("\n")[:-1]
        need(len(out) == len(lines), f"{p['name']}: the oracle gave {len(out)} answers to {len(lines)} inputs")
        for l, a in zip(lines, out): need(a != "?", f"{p['name']}: {p['matches']} does not take the arguments {short(l)} (types {p['args']})")
        return out
    return where, ask


def ask_lean(p, app, lines, tmp):
    where, ask = oracle(p, app, tmp); return where, ask(lines)


def locked(app):
    """The files that the sign-off covers."""
    f = os.path.join(app, "spec.lock")
    if os.path.isfile(f): return set(re.findall(r"^[0-9a-f]{64}\s+(\S+)", open(f).read(), re.M)), True
    f = os.path.join(app, "mil.json")
    return (set(json.load(open(f)).get("lock_files", [])) if os.path.isfile(f) else set()), False


# ---------------------------------------------------------------- planted bugs

TOKEN = re.compile(r'/\*.*?\*/|//[^\n]*|"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'|^[ \t]*#[ \t]*define[ \t]+\w+(?:\([^)\n]*\))?|^[ \t]*#[ \t]*(?!define\b|[ \t])(?:\\\n|[^\n])*'
                   r'|(?P<num>\b(?:0[xX][0-9a-fA-F]+|\d+)(?P<suffix>[uUlL]*)\b(?!\.))|(?P<word>[A-Za-z_]\w*)'
                   r'|(?P<op>->|<<=|>>=|<<|>>|<=|>=|==|!=|&&|\|\||\+\+|--|[-+*/%&|^]=|[-+*/%<>&|^])', re.S | re.M)
SWAP = {"<": "<=", "<=": "<", ">": ">=", ">=": ">", "==": "!=", "!=": "==", "+": "-", "-": "+", "*": "+", "/": "*", "%": "/", "&": "|", "|": "&", "^": "|",
        "<<": ">>", ">>": "<<", "&&": "||", "||": "&&", "+=": "-=", "-=": "+=", "*=": "+=", "&=": "|=", "|=": "&=", "^=": "|=", "<<=": ">>=", ">>=": "<<="}
REVERSE = {"<": ">=", "<=": ">", ">": "<=", ">=": "<"}  # (the swaps above change these only where both sides are equal)


def mutants(texts):
    out = []
    for f, s in texts.items():
        for m in TOKEN.finditer(s):
            t = m.group()
            if m["num"]: new = f"({int(t[:len(t) - len(m['suffix'])], 0) + 1}{m['suffix']})" if not re.fullmatch(r"0\d+[uUlL]*", t) else None
            elif m["op"]: new = SWAP.get(t)
            elif m["word"]: new = {"true": "false", "false": "true", "break": "", "continue": "", "min": "max", "max": "min"}.get(t)
            elif t[0] in "\"'" and len(t) > 2 and t[1] != "\\" and ord(t[1]) < 128: new = t[0] + ("x" if t[1] != "x" else "y") + t[2:]  # text
            else: new = None
            line = s.count("\n", 0, m.start()) + 1
            for new in (new, REVERSE.get(t) if m["op"] else None):
                if new is None: continue
                out.append((f, line, f"`{t}` to `{new or 'nothing'}`", s[:m.start()] + new + s[m.end():]))
    return out


def sample(all_mutants, rng, most):
    """At most `most`, spread over the lines: a table of constants must not crowd out the logic."""
    rng.shuffle(all_mutants)
    seen, ranked = {}, []
    for m in all_mutants:
        k = (m[0], m[1]); seen[k] = seen.get(k, 0) + 1; ranked.append((seen[k], len(ranked), m))
    return [m for _, _, m in sorted(ranked, key=lambda x: x[:2])]


# ---------------------------------------------------------------- one part

def test_part(p, here, app, seed, most, patience, tmp, tested):
    n, rng, step = p["name"], random.Random(seed), "step_of" in p
    texts = {s: open(os.path.join(here, s), encoding="utf-8").read() for s in p["sources"]}
    progress("at", 0, 0, f"{n}: asking Lean")
    kept, asked, where, left = answers(p, here, app, seed, tmp)
    files, frozen = locked(app)
    need(step or where.replace(".", "/") + ".lean" in files, f"{n}: {p['matches']} is defined in {where}, which the sign-off does not cover. A part must match the frozen spec")
    need(len(kept) >= max(500, p["runs"] // 10), f"{n}: only {len(kept)} of {asked} inputs meet {p.get('when')}. Give `cases` that do")
    need(len({w for _, w in kept}) > 1, f"{n}: every answer is {kept[0][1]}: this shows nothing")
    lines, want = map(list, zip(*kept))
    order = list(range(len(lines))); rng.shuffle(order); again = [lines[i] for i in order], [want[i] for i in order]

    def judge(texts, work, limit):
        """(verdict, why): 'agrees', 'differs', 'same code', or 'does not compile'."""
        run, err, code = build(p, texts, work, False)
        if run is None: return "does not compile", err, None
        if limit and code == original: return "same code", "", None
        bad = disagreement(run, lines, want, limit or patience)
        if bad: return "differs", (lines[bad[0]], want[bad[0]], bad[1], "as it ships"), code
        run, err, _ = build(p, texts, work, True)
        if run is None: return "does not compile", err, None
        bad = disagreement(run, *again, limit or 2 * patience)
        if bad: return "differs", (again[0][bad[0]], again[1][bad[0]], bad[1], "with memory checks"), code
        return "agrees", "", code

    original, start, whole = None, time.monotonic(), os.path.join(tmp, "whole"); shutil.rmtree(whole, ignore_errors=True); os.mkdir(whole)
    progress("at", 0, 0, f"{n}: comparing")
    verdict, why, original = judge(texts, whole, None)
    limit = max(3, 3 * (time.monotonic() - start))  # a planted bug may make it loop for ever
    if verdict == "does not compile": raise Failed(f"{n}: does not compile:\n{why[:3000]}")
    if verdict == "differs":
        raise Differs(f"{n} is not {p['matches']} ({why[3]}):\n  input:  {short(why[0])}\n  Lean:   {short(why[1])}\n  {n}: {short(why[2])}")
    print(f"{n}: agrees with {p['matches']} on {len(lines)} inputs, as it ships and with memory checks", flush=True)

    longer = ""
    if "design" in p and not step:
        more, same = by_design(p, app, seed, tmp, kept, left)
        if more:
            ls, ws = map(list, zip(*more))
            for run, how in ((os.path.join(tmp, "whole", "fast-run"), "as it ships"), (os.path.join(tmp, "whole", "exact-run"), "with memory checks")):
                bad = disagreement(run, ls, ws, min(patience, HUGE_SECONDS))
                if bad: raise Differs(f"{n} is not {p['design']}, the design ({how}), on arrays of about {longest(ls[bad[0]])} elements:\n  input:  {short(ls[bad[0]])}\n  the design: {short(ws[bad[0]])}\n  {n}: {short(bad[1])}")
            longer = f", and the design in {p['design']} on {len(ls)} longer ones (up to {max(map(longest, ls))} elements)"
        elif any(t.endswith("[]") for t in p["args"]): longer = ", the design was too slow for longer ones"
        print(f"{n}: the design in {p['design']} agrees with {p['matches']} on {same} inputs{', and the part agrees with it on ' + str(len(more)) + ' longer ones' if more else ''}", flush=True)

    planned, caught, survived, no_bug, bugs = sample(mutants(texts), rng, most), 0, [], 0, []
    def one(m):
        work = tempfile.mkdtemp(dir=tmp)
        try: return m, judge({**texts, m[0]: m[3]}, work, limit)[0]
        finally: shutil.rmtree(work, ignore_errors=True)
    with concurrent.futures.ThreadPoolExecutor(min(4, os.cpu_count() or 1)) as ex:
        at = 0
        while at < len(planned) and caught + len(survived) < most:
            progress("at", min(at, most), min(len(planned), most), f"bugs planted in {n}")
            batch = planned[at:at + min(16, most - caught - len(survived))]; at += len(batch)
            for m, v in ex.map(one, batch):
                if v == "differs": caught += 1; bugs.append(m)
                elif v == "agrees": survived.append(m)
                else: no_bug += 1
    total = caught + len(survived)
    need(total >= 1, f"{n}: no bug could be planted, so nothing says whether the test would notice one. `++` and `--` are never changed: write `count += 1`")
    if total < 5: print(f"{n}: NOTE: it is so small that only {total} bugs could be planted. Read it")
    for f, line, what, _ in sorted(survived, key=lambda m: m[:2]): print(f"  not noticed: {f}:{line}: {what}")
    print(f"{n}: {caught} of {total} planted bugs noticed ({no_bug} more changed nothing or did not compile)")
    size = f" (the longest array: {max(map(longest, lines))} elements)" if any(t.endswith("[]") for t in p["args"]) else ""
    only = f", only where {p['when']} holds" if "when" in p else ""
    need(caught / total >= p["min_score"], f"{n}: {caught / total:.2f} of the planted bugs noticed, below {p['min_score']}. Give `cases` that reach the code above, or simplify it" + (". A step belongs in a header of its own, without other code" if step or p.get("steps") else ""))
    tested[n] = {"part": p, "texts": texts, "lines": lines, "want": want, "limit": limit}
    if step:
        use, whole_part = used(tested[p["step_of"]], bugs, tmp), p["step_of"]
        need(use, f"{n}: none of the {caught} bugs that were noticed is in a file that {whole_part} has too. Put the step in a header that both have in their `sources`, and call it from {whole_part}")
        missed = {k for k, v in use.items() if not v}
        if missed:  # not every bug was tried: the ones that are left on these lines could show it
            rest = [m for m in planned[at:] if m[:2] in missed]
            with concurrent.futures.ThreadPoolExecutor(min(4, os.cpu_count() or 1)) as ex: rest = [m for m, v in ex.map(one, rest) if v == "differs"]
            use.update({k: v for k, v in used(tested[whole_part], rest, tmp).items() if v})
        not_used = ", ".join(f"{f}:{l}" for (f, l), v in use.items() if not v)
        if not_used:
            raise Differs(f"{n}: {whole_part} does not use it, or not all of it: bugs in {not_used} make the step wrong, but not {whole_part}. Call the step from {whole_part}. If it does: give {whole_part} `cases` that reach those lines, or, if it can never reach them (a check for what cannot happen there), move them out of the step into {n}")
        where_used = "; ".join(f"{f}, line{'s' if len(ls) > 1 else ''} {', '.join(map(str, ls))}" for f in dict.fromkeys(f for f, _ in use) for ls in [[l for g, l in use if g == f]])
        shared = sum(m[0] in tested[whole_part]["texts"] for m in bugs)
        rest = ", ".join(dict.fromkeys(m[0] for m in sorted(bugs, key=lambda m: m[:2]) if m[0] not in tested[whole_part]["texts"]))
        where_used += f", with {shared} of the {caught} noticed bugs" + (f"; the rest in {rest}, which {whole_part} does not have" if rest else "")
        print(f"{n}: {whole_part} uses the code that both share ({where_used})")
        if 2 * shared < caught: print(f"{n}: NOTE: most of what was tested is not in {whole_part}. {rest} should only call the step. Read it")
        return f"tested, not proven: {n} is {p['matches']}, a step of the design in {p['design']} (module {where}): {len(lines)} inputs{size}, {caught} of {total} planted bugs noticed (at least {p['min_score']:.0%} asked for), and {whole_part} uses the code that both share ({where_used}), seed {seed}"
    if "design" not in p and holes(app): only += ", not tied to a design"
    elif "design" in p and not p.get("steps"): only += ", no step of the design matched"
    return f"tested, not proven: {n} is {p['matches']} (module {where}{'' if frozen else ', not frozen'}): {len(lines)} inputs{size}{only}{longer}, {caught} of {total} planted bugs noticed (at least {p['min_score']:.0%} asked for), seed {seed}"


def used(whole, bugs, tmp):
    """Does the whole part use the code of a step? `bugs` are those that the step's test noticed. For each line of the files
    that both share, does one of them make the whole part wrong too? {(file, line): it does}"""
    p = whole["part"]; lines = {}
    for m in bugs:
        if m[0] in whole["texts"]: lines.setdefault(m[:2], []).append(m)
    def wrong(m):
        work = tempfile.mkdtemp(dir=tmp)
        try:
            run, _, _ = build(p, {**whole["texts"], m[0]: m[3]}, work, False)
            return run is not None and disagreement(run, whole["lines"], whole["want"], whole["limit"]) is not None
        finally: shutil.rmtree(work, ignore_errors=True)
    with concurrent.futures.ThreadPoolExecutor(min(4, os.cpu_count() or 1)) as ex:
        return dict(sorted(zip(lines, ex.map(lambda ms: any(map(wrong, ms)), lines.values()))))


def main():
    a = argparse.ArgumentParser(); a.add_argument("config"); a.add_argument("--seed", type=int, default=None)
    a.add_argument("--part"); a.add_argument("--max-mutants", type=int, default=60)
    a.add_argument("--timeout", type=int, default=600); a.add_argument("--app"); a.add_argument("--audit", action="store_true"); a = a.parse_args()
    sys.stdout.reconfigure(line_buffering=True); progress("step", "native")
    seed = a.seed if a.seed is not None else random.SystemRandom().randrange(10**9)
    try:
        here, parts = load(a.config); app = os.path.abspath(a.app) if a.app else os.path.dirname(here)
        h = header(parts); f = os.path.join(here, "mil_native.h")
        if not os.path.isfile(f) or open(f).read() != h:
            need(not a.audit, "native/mil_native.h is not the one for native.json: run `mil native`")
            open(f, "w").write(h); print(f"wrote {f}")
        done, tested = [], {}
        also = next((p["step_of"] for p in parts if p["name"] == a.part and "step_of" in p), None)
        with tempfile.TemporaryDirectory(prefix="mil-native-") as tmp:
            for p in parts:
                p["header"] = h
                if a.part in (None, p["name"]) or p["name"] == also: done.append(test_part(p, here, app, seed, a.max_mutants, a.timeout, tmp, tested))
        need(done, f"no part {a.part}")
        for l in done: print(l)
    except (Failed, KeyError, ValueError, TypeError, OSError) as e:
        print(f"mil native: FAILED (seed {seed}): {e}", file=sys.stderr); sys.exit(3 if isinstance(e, Differs) else 1)


if __name__ == "__main__": main()
