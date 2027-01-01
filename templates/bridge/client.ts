/* Call the bridge from TypeScript: copy this file into your application (Node.js only, no packages).

    const rules = new Bridge("/opt/rules/appname-bridge", { timeoutMs: 2000 });
    await rules.call("maxOf", { a: 3, b: 5 });    // 5

It keeps one bridge program running and starts a fresh one after a crash or a timeout. It never returns a
guess: without an answer to this very request the promise is rejected. `timeoutMs` covers the whole call,
including the wait for earlier calls. A whole number above 2^53 is a bigint, both ways: a number would be rounded.
*/
import { spawn } from "node:child_process";
import type { ChildProcessWithoutNullStreams } from "node:child_process";

/** What an answer can be. Compare it (`=== true`), do not only test whether it is truthy. */
export type Value = null | boolean | string | number | bigint | Value[] | { [name: string]: Value };

/** The bridge refused the request: a field is wrong, or the rule does not allow these inputs. */
export class Refused extends Error {
  override name = "Refused";
}

/** No trustworthy answer: the bridge did not start, crashed, was busy or took too long. Nothing was
decided; calling again is safe. */
export class NoAnswer extends Error {
  override name = "NoAnswer";
}

type Reply = { ok: Value } | { error: Value };
type Job = { id: number; line: string; end: number; timer: NodeJS.Timeout; resolve: (r: Reply) => void; reject: (e: Error) => void };

export class Bridge {
  readonly program: string;
  readonly timeoutMs: number;
  #lastId = 0;
  #waiting: Job[] = [];
  #current: Job | null = null;
  #child: ChildProcessWithoutNullStreams | null = null;
  #received: Buffer[] = [];

  constructor(program: string, options: { timeoutMs?: number } = {}) {
    this.program = program;
    this.timeoutMs = options.timeoutMs ?? 5000;
  }

  async call(fn: string, args: Record<string, unknown> = {}): Promise<Value> {
    if (Object.hasOwn(args, "fn") || Object.hasOwn(args, "id")) throw new TypeError("`fn` and `id` are the protocol's own fields");
    const reply = await this.ask({ fn, ...args });
    if ("ok" in reply) return reply.ok;
    throw new Refused(String(reply.error));
  }

  /** One request, as an object; the reply, `{ok: …}` or `{error: …}`. */
  async ask(request: Record<string, unknown>): Promise<Reply> {
    const id = ++this.#lastId;
    const line = write({ ...request, id }) + "\n";
    return new Promise((resolve, reject) => {
      // calls take turns, so the one that runs out of time first is the one the program is working on
      const timer = setTimeout(() => this.#fail(`no answer within ${this.timeoutMs} ms`), this.timeoutMs);
      const job: Job = { id, line, resolve, reject, timer, end: performance.now() + this.timeoutMs };
      this.#waiting.push(job);
      this.#next();
    });
  }

  /** Stop the program. Calls that have no answer yet are rejected; a later call starts it again. */
  close(): void {
    const waiting = this.#waiting.splice(0);
    this.#fail("closed");
    for (const job of waiting) this.#reject(job, "closed");
  }

  #reject(job: Job, why: string): void {
    clearTimeout(job.timer);
    job.reject(new NoAnswer(`${this.program}: ${why}`));
  }

  #next(): void {
    if (this.#current) return;
    let job = this.#waiting.shift();
    // (a timer can be a millisecond early)
    while (job && performance.now() > job.end - 2) {
      this.#reject(job, `busy for ${this.timeoutMs} ms`);
      job = this.#waiting.shift();
    }
    if (!job) return;
    this.#current = job;
    try {
      this.#running().stdin.write(job.line);
    } catch (e) {
      this.#fail(String(e));
    }
  }

  #running(): ChildProcessWithoutNullStreams {
    const old = this.#child;
    if (old && old.exitCode === null && old.signalCode === null) return old;
    this.#stop();
    // detached: a process group of its own, so that #stop reaches what a wrapper script started
    const child = spawn(this.program, [], { stdio: ["pipe", "pipe", "inherit"], detached: true }) as unknown as ChildProcessWithoutNullStreams;
    this.#child = child;
    // what an earlier program still says is nobody's answer
    const broken = (why: string) => { if (child === this.#child) this.#fail(why); };
    child.on("error", (e) => broken(e.message));
    child.on("close", (code, signal) => broken(`the program stopped (${signal ?? `exit code ${code}`})`));
    child.stdin.on("error", (e) => broken(e.message));
    child.stdout.on("error", (e) => broken(e.message));
    child.stdout.on("data", (data: Buffer) => { if (child === this.#child) this.#read(data); });
    // a program that waits for requests does not keep the application from ending; a call does, by its timer
    child.unref();
    for (const s of [child.stdin, child.stdout]) (s as unknown as { unref?: () => void }).unref?.();
    return child;
  }

  #read(data: Buffer): void {
    const job = this.#current;
    if (!job) return this.#fail("a line that nobody asked for");
    this.#received.push(data);
    if (data.at(-1) !== 10) return;
    let reply: Reply;
    try {
      reply = replyTo(job.id, Buffer.concat(this.#received.splice(0)));
    } catch (e) {
      return this.#fail(String(e));
    }
    clearTimeout(job.timer);
    this.#current = null;
    job.resolve(reply);
    this.#next();
  }

  /** The program can no longer be trusted: stop it, and go on with a new one. */
  #fail(why: string): void {
    const job = this.#current;
    this.#current = null;
    this.#stop();
    if (job) this.#reject(job, why);
    this.#next();
  }

  #stop(): void {
    const child = this.#child;
    this.#child = null;
    this.#received = [];
    if (!child) return;
    if (child.pid !== undefined && child.exitCode === null && child.signalCode === null) {
      try { process.kill(-child.pid, "SIGKILL"); } catch { child.kill("SIGKILL"); }
    }
    child.stdin?.destroy();
    child.stdout?.destroy();
  }
}

function replyTo(id: number, line: Buffer): Reply {
  const reply: unknown = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(line), exact);
  if (typeof reply === "object" && reply !== null && !Array.isArray(reply) && "id" in reply && reply.id === id) {
    const { id: _, ...rest } = reply;
    if (["ok", "error"].includes(Object.keys(rest).join())) return rest as Reply;
  }
  throw new Error("the program's answer is not an answer to this request");
}

/** For JSON.parse: a number that JavaScript would round becomes a bigint, or an error. */
function exact(_name: string, value: unknown, context?: { source?: string }): unknown {
  if (typeof value !== "number" || Number.isSafeInteger(value) || (Number.isFinite(value) && !Number.isInteger(value))) return value;
  if (context?.source && /^-?\d+$/.test(context.source)) return BigInt(context.source);
  throw new RangeError(`the answer has a number that JavaScript would round (${value}); Node.js 22 or later can read it`);
}

/** JSON, but nothing is rounded, left out or changed on the way: what cannot be sent exactly is a TypeError. */
function write(x: unknown): string {
  if (x === null || typeof x === "boolean" || typeof x === "string") return JSON.stringify(x);
  if (typeof x === "bigint") return String(x);
  if (typeof x === "number") {
    if (Number.isSafeInteger(x)) return String(x);
    throw new TypeError(Number.isInteger(x) ? `${x} may already be rounded: use a bigint` : `${x} is not a whole number: rounding would change the question`);
  }
  if (Array.isArray(x)) return `[${Array.from(x, write).join()}]`;
  if (typeof x === "object" && [Object.prototype, null].includes(Object.getPrototypeOf(x))) {
    return `{${Object.entries(x).map(([k, v]) => `${JSON.stringify(k)}:${write(v)}`).join()}}`;
  }
  throw new TypeError(`${typeof x === "object" ? x.constructor?.name : typeof x} cannot be sent: use numbers, text, true/false, null, lists and plain objects`);
}
