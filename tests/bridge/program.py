#!/usr/bin/env python3
"""A bridge program that misbehaves, to test a client with: each function of `cases.json` goes wrong in its own way."""
import json, sys, time
for line in sys.stdin:
    r = json.loads(line)
    f = r["fn"]
    if f == "hang": time.sleep(60)
    if f == "crash": sys.exit(3)
    if f == "half": sys.stdout.write('{"ok": 1'); sys.stdout.flush(); sys.exit(0)
    if f == "garbage": print("Segmentation fault", flush=True); continue
    if f == "refuse": print(json.dumps({"error": "no", "id": r["id"]}), flush=True); continue
    if f == "number": print(5, flush=True); continue
    if f == "neither": print(json.dumps({"id": r["id"]}), flush=True); continue
    if f == "both": print(json.dumps({"id": r["id"], "ok": 1, "error": "no"}), flush=True); continue
    if f == "nobody's": print(json.dumps({"ok": 1}), flush=True); continue
    if f == "another's": print(json.dumps({"id": r["id"] - 1, "ok": 1}), flush=True); continue
    if f == "twice": print(json.dumps({"id": r["id"], "ok": 1}), flush=True); time.sleep(0.05)
    if f == "slow": time.sleep(0.01)
    if f == "second": time.sleep(0.4)
    print(json.dumps({"id": r["id"], "ok": r.get("n")}), flush=True)
