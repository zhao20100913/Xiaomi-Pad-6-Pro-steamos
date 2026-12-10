#!/usr/bin/env python3
"""Watch CI runs; print step transitions and failures. Exits when all runs finish."""
import json, sys, time, urllib.request

REPO = "zhao20100913/Xiaomi-Pad-6-Pro-steamos"
TOK = open("/root/workspace/.gh/env").read().split("GH_TOKEN=")[1].strip().splitlines()[0]
H = {"Authorization": "Bearer " + TOK, "Accept": "application/vnd.github+json",
     "User-Agent": "dsh-watch"}


def api(path):
    req = urllib.request.Request("https://api.github.com" + path, headers=H)
    last = None
    for _ in range(5):
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                return json.loads(r.read() or b"{}")
        except Exception as e:
            last = e
            time.sleep(5)
    raise SystemExit(f"api {path}: {last}")


def log(*a):
    print(time.strftime("%H:%M:%S"), *a, flush=True)


def main():
    run_ids = sys.argv[1:]
    if not run_ids:
        raise SystemExit("usage: watch_runs.py <run_id> [run_id...]")
    seen = {}
    done = set()
    while len(done) < len(run_ids):
        for rid in run_ids:
            if rid in done:
                continue
            try:
                run = api(f"/repos/{REPO}/actions/runs/{rid}")
                jobs = api(f"/repos/{REPO}/actions/runs/{rid}/jobs")["jobs"]
            except SystemExit as e:
                log("warn", e)
                continue
            for j in jobs:
                for s in j["steps"]:
                    key = (rid, j["id"], s["number"])
                    state = (s["status"], s["conclusion"])
                    if seen.get(key) != state:
                        seen[key] = state
                        if s["status"] != "pending":
                            log(f"run {rid} {j['name']} #{s['number']} {s['name']}: "
                                f"{s['status']} {s['conclusion'] or ''}")
            if run["status"] == "completed":
                log(f"run {rid} DONE {run['conclusion']}  {run['html_url']}")
                done.add(rid)
        if len(done) < len(run_ids):
            time.sleep(45)
    log("all runs finished")


if __name__ == "__main__":
    main()
