// The TypeScript bridge client against programs that misbehave: `node client_test.ts <client.ts's directory>`.
import childProcess, { execFileSync, spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { syncBuiltinESMExports } from "node:module";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { isDeepStrictEqual } from "node:util";

const file = resolve(process.argv[2]!, "client.ts");
const { Bridge, NoAnswer, Refused } = await import(file);
const program = join(import.meta.dirname, "program.py");
const sleep = (ms: number) => new Promise((done) => setTimeout(done, ms));
let passed = 0;
function check(what: string, ok: boolean) {
  if (!ok) { console.log(`client_test.ts: FAILED: ${what}`); process.exit(1); }
  passed++;
}
async function raises(kind: new (...a: any[]) => Error, call: () => Promise<unknown>) {
  try { await call(); } catch (e) { return e instanceof kind; }
  return false;
}
// the cases, with their large numbers as bigints
const { cases } = JSON.parse(readFileSync(join(import.meta.dirname, "cases.json"), "utf8"), ((_: string, v: unknown, c: { source: string }) =>
  typeof v === "number" && !Number.isSafeInteger(v) ? BigInt(c.source) : v) as any);

const b = new Bridge(program, { timeoutMs: 1000 });
const kinds: Record<string, any> = { refused: Refused, "no answer": NoAnswer };
for (const [name, fn, n, want] of cases) {
  const start = performance.now();
  check(`${name}: ${want}`, want === "the same" ? isDeepStrictEqual(await b.call(fn, { n }), n) : await raises(kinds[want], () => b.call(fn, { n })));
  check(`${name}: reported in time`, performance.now() - start < 5000);
  check(`${name}: the next call gets its own answer`, (await b.call("echo", { n: 7 })) === 7);
}

// a line too many: never taken for the next call's answer, whether it comes before that call or during it
await b.call("twice", { n: 1 });
await sleep(200);
check("an extra line, before the next call", (await b.call("echo", { n: 8 })) === 8);
await b.call("twice", { n: 1 });
check("an extra line, during the next call", await b.call("echo", { n: 8 }).then((x: unknown) => x === 8, (e: unknown) => e instanceof NoAnswer));
check("after it, the next call gets its own answer", (await b.call("echo", { n: 9 })) === 9);

// nothing is changed on the way to the program
const loop: unknown[] = []; loop.push(loop);
for (const [what, n] of Object.entries({ "a decimal": 2.5, "a number that may be rounded": 2 ** 53, infinity: Infinity, "not a number": NaN, undefined: undefined,
  "a field that is undefined": { a: undefined }, "a decimal in a list": [1, 2.5], "a list with a gap": [1, , 3], "a date": new Date(0), "a map": new Map([[1, 2]]),
  "a set": new Set([1]), "a function": () => 1, "typed numbers": new Uint8Array(2) }))
  check(`${what} is never sent`, await raises(TypeError, () => b.call("echo", { n })));
check("a list that contains itself is never sent", await raises(Error, () => b.call("echo", { n: loop })));
check("a field named like the protocol's is refused", (await raises(TypeError, () => b.call("echo", { id: 3 }))) && (await raises(TypeError, () => b.call("echo", { fn: "x" }))));
const large = "é🎉x".repeat(700_000);
check("a large request and reply", (await b.call("echo", { n: large })) === large);
check("a missing program is an error", await raises(NoAnswer, () => new Bridge("/none/such").call("echo")));
check("a program that may not be run is an error", await raises(NoAnswer, () => new Bridge(join(import.meta.dirname, "cases.json")).call("echo")));

const d = mkdtempSync(join(tmpdir(), "mil-client-"));
try {
  // a wrapper script: the program it starts must die with it
  const wrapper = join(d, "wrapper");
  writeFileSync(wrapper, `#!/bin/sh\n'${program}' ${d}\nexit 0\n`, { mode: 0o755 });
  const w = new Bridge(wrapper, { timeoutMs: 1000 });
  check("behind a wrapper script: an answer", (await w.call("echo", { n: 4 })) === 4);
  check("behind a wrapper script: the timeout holds", await raises(NoAnswer, () => w.call("hang")));
  await sleep(100);
  check("behind a wrapper script: nothing is left running", spawnSync("pgrep", ["-f", `program.py ${d}`]).status === 1);

  // calls at the same time
  const many = await Promise.all(Array.from({ length: 300 }, (_, n) => b.call("echo", { n })));
  check("300 calls at once get their own answers", many.every((x, n) => x === n));
  const start = performance.now();
  const waits = await Promise.all(Array.from({ length: 5 }, async () => [await raises(NoAnswer, () => b.call("hang")), performance.now() - start]));
  check(`nobody waits longer than the timeout (${Math.round(Math.max(...waits.map((w) => w[1] as number)))} ms)`, waits.every(([no, ms]) => no && (ms as number) < 1800));
  const first = raises(NoAnswer, () => b.call("hang"));
  await sleep(500);
  const second = performance.now();
  check("the wait for an earlier call counts", (await raises(NoAnswer, () => b.call("hang"))) && performance.now() - second < 1300 && (await first));
  // (counted here: a program that is stopped at once has no time to report its own start)
  const { spawn } = childProcess;
  let starts = 0;
  childProcess.spawn = ((...a: Parameters<typeof spawn>) => { starts++; return spawn(...a); }) as typeof spawn;
  syncBuiltinESMExports();
  const c = new Bridge(program, { timeoutMs: 500 });
  await Promise.all(Array.from({ length: 100 }, () => raises(NoAnswer, () => c.call("hang"))));
  childProcess.spawn = spawn;
  syncBuiltinESMExports();
  check(`calls that waited too long do not each start a program (${starts} starts for 100 calls)`, starts >= 1 && starts <= 10);
  c.close();
  check("after them, the next call gets its own answer", (await b.call("echo", { n: 2 })) === 2);
  // one that fails in the middle does not take the others with it
  const mixed = await Promise.allSettled([b.call("echo", { n: 1 }), b.call("crash"), b.call("echo", { n: 3 }), b.call("refuse"), b.call("echo", { n: 5 })]);
  check("one failed call among others", isDeepStrictEqual(mixed.map((r) => r.status === "fulfilled" ? r.value : r.reason.name), [1, "NoAnswer", 3, "Refused", 5]));

  // close
  const closing = [b.call("hang"), b.call("echo", { n: 1 })].map((p) => raises(NoAnswer, () => p));
  await sleep(50);
  const closed = performance.now();
  b.close();
  check("close rejects the calls without an answer, at once", (await Promise.all(closing)).every(Boolean) && performance.now() - closed < 500);
  check("a call after close starts the program again", (await b.call("echo", { n: 6 })) === 6);

  // the application can end while the program waits for requests, and the program ends with it
  const script = join(d, "app.ts");
  writeFileSync(script, `import { Bridge } from ${JSON.stringify(file)};\nconsole.log(await new Bridge(${JSON.stringify(wrapper)}).call("echo", { n: 1 }));\n`);
  check("an application that is done ends", execFileSync(process.execPath, [script], { timeout: 10_000 }).toString() === "1\n");
  await sleep(300);
  check("its program ends too", spawnSync("pgrep", ["-f", `program.py ${d}`]).status === 1);
} finally {
  rmSync(d, { recursive: true });
}
b.close();
console.log(`client_test.ts: ${passed} passed, 0 failed`);
