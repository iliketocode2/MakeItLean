#!/usr/bin/env python3
"""tests/native/test.py: `tools/native.py` accepts right parts and refuses wrong ones, each for the expected reason.
The definitions are LeanKV's (examples/kvstore, which must be built)."""
import concurrent.futures, json, os, subprocess, sys, tempfile

ROOT = os.path.realpath(os.path.join(os.path.dirname(__file__), "..", ".."))
CRC = open(os.path.join(ROOT, "examples/kvstore/native/crc32c.c")).read()
BYTEWISE = """static uint32_t step(uint32_t c, uint8_t b) { c ^= b; for (int k = 0; k < 8; k++) c = c & 1 ? (c >> 1) ^ 0x82F63B78u : c >> 1; return c; }
uint32_t part(const uint8_t *p, size_t n) { uint32_t c = ~0u; %s for (size_t i = 0; i < n; i++) c = step(c, p[i]); %s return ~c; }
"""
STUFF = """size_t part(const uint8_t *p, size_t n, uint8_t *out, size_t cap) {
  size_t k = 0;
  for (size_t i = 0; i < n; i++) { out[k++] = p[i]; if (p[i] == 0xC7) out[k++] = 0; }
  return k;
}
"""
crc = dict(matches="LeanKV.Spec.crc32c", module="LeanKV.Spec.Log", args=["u8[]"], returns="u32")
stuff = dict(matches="LeanKV.Spec.stuff", module="LeanKV.Spec.Log", args=["u8[]"], returns="u8[]", capacity=[2, 0])
prefix = size = dict(matches="LeanKV.Spec.commonPrefixLen", module="LeanKV.Spec.Store", args=["u8[]", "u8[]"], returns="u64")
PREFIX = "uint64_t part(const uint8_t *a, size_t n, const uint8_t *b, size_t m) { size_t i = 0; while (i < n && i < m && a[i] == b[i]) i++; return i; }\n"

# name, the part, its source, what the script must say (None: it is accepted), more files
CASES = [
    ("a right part", crc, BYTEWISE % ("", ""), None),
    ("an array result", stuff, STUFF, None),
    ("two arrays, only where the spec's condition holds", {**size, "when": "LeanKV.Spec.bytesLt"}, PREFIX, None),
    ("a header by another name", {**crc, "sources": ["part.c", "table.inc"]}, '#include "table.inc"\n' + BYTEWISE % ("", ""), None, {"table.inc": "/* nothing */\n"}),
    ("the app's own inputs", {**crc, "cases": "cases.py"}, BYTEWISE % ("", ""), None, {"cases.py": "def part(rng): return [rng.randbytes(rng.randint(0, 9))]\n"}),
    ("wrong for one length", crc, BYTEWISE % ("if (n == 33) c = 0;", ""), "is not LeanKV.Spec.crc32c (as it ships)"),
    ("wrong when its input is not aligned", crc, BYTEWISE % ("if ((uintptr_t)p % 16 == 5) c = 0;", ""), "is not LeanKV.Spec.crc32c (as it ships)"),
    ("remembers earlier calls", crc, "static uint32_t calls;\n" + BYTEWISE % ("if (++calls == 9000) c = 0;", ""), "is not LeanKV.Spec.crc32c"),
    ("reads past the end", crc, BYTEWISE % ("volatile uint8_t x = p[n]; (void)x;", ""), "heap-buffer-overflow"),
    ("undefined behavior", crc, BYTEWISE % ("volatile int s = 40; volatile int x = 1 << s; (void)x;", ""), "runtime error"),
    ("writes past the end", stuff, STUFF.replace("size_t k = 0;", "size_t k = 0; if (cap == 16) out[cap] = 1;"), "heap-buffer-overflow"),
    ("changes its input", crc, BYTEWISE % ("", "if (n > 20) ((uint8_t *)p)[3] ^= 1;"), "changed-its-input"),
    ("never stops", crc, BYTEWISE % ("while (n == 17) c++;", ""), "took too long"),
    ("crashes", crc, BYTEWISE % ("if (n == 21) __builtin_trap();", ""), "stopped with exit code"),
    ("another type", crc, (BYTEWISE % ("", "")).replace("uint32_t part", "uint64_t part"), "does not compile"),
    ("an open hole", {**crc, "matches": "LeanKV.Spec.Impl.recover"}, BYTEWISE % ("", ""), "sorryAx"),
    ("not a locked definition", {**crc, "matches": "Nat.log2", "args": ["u32"], "returns": "u64"}, "uint64_t part(uint32_t n) { return n ? 31 - __builtin_clz(n) : 0; }\n", "the sign-off does not cover"),
    ("arguments the definition does not take", {**crc, "args": ["u32[]"]}, "uint32_t part(const uint32_t *p, size_t n) { return 0; }\n", "does not take the arguments"),
    ("a condition that is almost never met", {**size, "when": "LeanKV.Spec.bytesLt", "cases": "cases.py", "runs": 1000}, PREFIX, "inputs meet",
     {"cases.py": "def part(rng): return [[1], [1]]\n"}),
    ("a count in bytes that is never added up in time", {**crc, "matches": "LeanKV.Spec.stuff", "returns": "u8[]", "capacity": [2, 0]},
     STUFF.replace("size_t k = 0;", "size_t k = 0; uint8_t seen = 0; for (size_t i = 0; i < n; i++) seen += p[i] == 1; size_t ones = 0; for (size_t i = 0; i < n; i++) ones += p[i] == 1; if (ones > 4000 && seen != ones) return 0;"), "is not LeanKV.Spec.stuff"),
    ("a very small right part", {**crc, "matches": "LeanKV.Spec.stuffByte", "args": ["u8"], "returns": "u8[]", "capacity": [0, 2]},
     "size_t part(uint8_t b, uint8_t *out, size_t cap) { *out = b; if (b == 199) out[1] = 0; return b == 199 ? 2 : 1; }\n", None),
    ("reads memory that nothing was written to", crc, BYTEWISE % ("uint8_t t[64]; if (n > 0 && n < 20) t[n] = 1; if (t[40] == 0xFE) c = 0;", ""), "is not LeanKV.Spec.crc32c"),
    ("inputs that would not show a bug", {**crc, "min_score": 1}, CRC.replace("crc32c(", "part("), "of the planted bugs noticed, below 1"),
    # realistic mistakes that only a long array, or the same place used again, brings out
    ("a 16-bit count", prefix, "uint64_t part(const uint8_t *a, size_t n, const uint8_t *b, size_t m) { uint16_t i = 0; while (i < n && i < m && a[i] == b[i]) i++; return i; }\n", "is not LeanKV"),
    ("a fixed buffer of 4096", crc, "#include <string.h>\n" + BYTEWISE.replace("uint32_t part(", "static uint8_t t[4096];\nuint32_t part(") % ("memcpy(t, p, n);", ""), "is not LeanKV.Spec.crc32c (as it ships)"),
    ("keeps the last answer by address and length", crc, "static const uint8_t *q; static size_t m; static uint32_t old;\n" + BYTEWISE % ("if (p == q && n == m && n) return old;", "q = p; m = n; old = ~c;"), "is not LeanKV.Spec.crc32c (as it ships)"),
    ("a condition that nobody signed", {**crc, "args": ["u8[]"], "when": "List.isEmpty"}, BYTEWISE % ("", ""), "The condition must be one of the frozen spec's"),
    ("a source outside the folder", {**crc, "sources": ["../x.c"]}, "", "is not a file in native/"),
    ("a flag that loads a plugin", {**crc, "flags": ["-fplugin=x.so"]}, BYTEWISE % ("", ""), "is not allowed"),
]


def run(case):
    name, part, source, want, more = (*case, {})[:5]
    with tempfile.TemporaryDirectory(prefix="mil-native-test-") as d:
        for f, s in {"part.c": source, **more}.items(): open(os.path.join(d, f), "w").write(s)
        json.dump({"parts": [{"name": "part", "sources": ["part.c"], "runs": 10000, **part}]}, open(os.path.join(d, "native.json"), "w"))
        try:
            p = subprocess.run([sys.executable, "-I", os.path.join(ROOT, "tools/native.py"), "--app", os.path.join(ROOT, "examples/kvstore"),
                                "--max-mutants", "12", "--timeout", "15", os.path.join(d, "native.json")], capture_output=True, text=True, timeout=400)
        except subprocess.TimeoutExpired: return name, want, "no answer after 400 s", False
        out = p.stdout + p.stderr
        ok = (p.returncode == 0 and "tested, not proven: part is" in out) if want is None else (p.returncode in (1, 3) and want in out and "tested, not proven" not in out)
        return name, want, out, ok


only = sys.argv[1:]
with concurrent.futures.ThreadPoolExecutor(4) as ex:
    bad = 0
    for name, want, out, ok in ex.map(run, [c for c in CASES if not only or any(o in c[0] for o in only)]):
        if ok: print(f"{'accepted' if want is None else 'refused'}: {name}", flush=True)
        else: bad += 1; print(f"FAILED: {name}: wanted {want or 'acceptance'}, got:\n{out[-1500:]}", flush=True)
sys.exit(f"native: FAILED: {bad} cases" if bad else print("native: all cases as expected"))
