#!/usr/bin/env python3
"""Decides whether a commit is verified. Anything missing means that it is not."""
import json
import os
import subprocess
import sys

MAX_ATTEMPTS = 3
JOBS = {
    "linux": {"title": "Linux", "zones": ["UTC", "Asia/Tokyo"]},
    "ios18": {"title": "iOS 18 (minimum)", "zones": ["UTC", "America/New_York"],
              "xcode": "Xcode 16.4 ", "sdk": "18.5", "os": "18.5", "device": "iPhone 16"},
    "ios26": {"title": "iOS 26 (newer)", "zones": ["UTC", "America/New_York"],
              "xcode": "Xcode 26.3 ", "sdk": "26.2", "os": "26.2", "device": "iPhone 17"},
}
# These say nothing about the code, so a new attempt is allowed.
INFRASTRUCTURE = {"infrastructure-unavailable", "simulator-unavailable"}
FAILED = {"build-failure", "test-failure"}


def classify(key, need, job):
    """Returns (class, reason, evidence) for one required job."""
    want, result = JOBS[key], need.get("result", "missing")
    text = (need.get("outputs") or {}).get("evidence") or ""
    try:
        e = json.loads(text) if text else {}
    except ValueError:
        return "configuration-error", "the evidence cannot be read", {}
    if result != "success":
        if e and e.get("class") not in (None, "verified"):
            return e["class"], e.get("reason") or "see its log", e
        if job is None:
            return "configuration-error", f"result: {result}, and GitHub does not list the job", e
        # GitHub says "abandoned" when it found no runner, and "cancelled" when someone stopped the waiting.
        if result in ("abandoned", "cancelled") and not job.get("steps"):
            return "infrastructure-unavailable", "no runner started the job: none was free, or it was cancelled while waiting", e
        if result == "skipped":
            return "configuration-error", "the job was skipped", e
        if result == "failure" and not any(s.get("conclusion") == "cancelled" for s in job["steps"]):
            return "configuration-error", "the job failed before it could test, see its log", e
        return "stopped", f"it began, but ended without a result ({result})", e
    problems = []
    if not e or e.get("class") != "verified":
        problems.append("no evidence")
    runs = e.get("runs", [])
    if [r.get("zone") for r in runs] != want["zones"]:
        problems.append("a test run is missing")
    for r in runs:
        if not r.get("total") or r.get("passed") != r["total"] or r.get("failed") or r.get("skipped"):
            problems.append(f"{r.get('zone')}: {r.get('passed')} of {r.get('total')} passed")
        for field in ("os", "device"):
            if field in want and r.get(field) != want[field]:
                problems.append(f"{field} is {r.get(field)}")
    if "xcode" in want:
        if not str(e.get("xcode", "")).startswith(want["xcode"]):
            problems.append(f"wrong Xcode: {e.get('xcode')}")
        if e.get("sdk") != want["sdk"] or e.get("binary") != [f"IOS 18.0 {want['sdk']}"]:
            problems.append(f"wrong SDK or minimum system: {e.get('sdk')}, {e.get('binary')}")
        if e.get("build") != "passed":
            problems.append("no build result")
    return ("configuration-error", "; ".join(problems), e) if problems else ("verified", "", e)


def decide(commit, needs, jobs, attempt, expected=None):
    """Returns (verdict, reasons, {job: (class, reason, evidence)})."""
    rows = {key: classify(key, needs.get(key, {}), jobs.get(key)) for key in JOBS}
    reasons = [f"{JOBS[k]['title']}: {c}. {r}" for k, (c, r, _) in rows.items() if c != "verified"]
    if len(commit) != 40:
        reasons.append(f"'{commit}' is not a full commit")
    done = {k: e for k, (c, _, e) in rows.items() if c == "verified"}
    for key, e in done.items():
        if e.get("commit") != commit:
            reasons.append(f"{JOBS[key]['title']} tested {e.get('commit')}, not {commit}")
    totals = {r["total"] for e in done.values() for r in e["runs"]}
    names = {r["names"] for e in done.values() for r in e["runs"]}
    if len(totals) > 1 or len(names) > 1:
        reasons.append(f"the jobs did not run the same tests: {sorted(totals)}")
    if expected and totals and totals != {int(expected)}:
        reasons.append(f"{expected} tests were expected, {sorted(totals)} ran")
    if attempt > MAX_ATTEMPTS:
        reasons.append(f"attempt {attempt} is over the limit of {MAX_ATTEMPTS}")
    if not reasons:
        return "VERIFIED", [], rows
    if any(c in FAILED for c, _, _ in rows.values()):
        return "FAILED", reasons, rows
    return "INCOMPLETE", reasons, rows


def seconds(job):
    from datetime import datetime
    if not job or not job.get("steps") or not job.get("completed_at"):
        return "-"
    a, b = (datetime.fromisoformat(job[k].replace("Z", "+00:00")) for k in ("started_at", "completed_at"))
    return f"{int((b - a).total_seconds())} s"


def report(commit, verdict, reasons, rows, jobs, attempt, run_url, workflow_sha):
    first = {"VERIFIED": "VERIFIED on Linux and in the iPhone simulator",
             "FAILED": "FAILED",
             "INCOMPLETE": "INCOMPLETE. This is neither a pass nor a failure of the code"}[verdict]
    lines = [f"# {first}", "", f"Tested commit: `{commit}`  ", f"Workflow commit: `{workflow_sha}`", ""]
    lines += [f"- {r}" for r in reasons] + ([""] if reasons else [])
    lines += ["| Job | Result | Commit | Tools | Ran on | Zone | Passed | Failed | Skipped | Job time |",
              "|---|---|---|---|---|---|---|---|---|---|"]
    for key, (kind, _, e) in rows.items():
        tools = "<br>".join(x for x in (e.get("xcode"), e.get("swift"), e.get("sdk") and "iOS SDK " + e["sdk"]) if x)
        for r in e.get("runs") or [{}]:
            where = f"{r['device']}, {r['platform']} {r['os']}" if r.get("os") else ("Linux" if key == "linux" else "-")
            zone = r.get("zone", "-")
            if "expected_offset" in r and r.get("offset") != r["expected_offset"]:
                zone += " (not confirmed)"
            lines.append(f"| {JOBS[key]['title']} | {kind} | `{e.get('commit', '-')[:7]}` | {tools or '-'} | {where} | {zone} "
                         f"| {r.get('passed', '-')} of {r.get('total', '-')} | {r.get('failed', '-')} | {r.get('skipped', '-')} "
                         f"| {seconds(jobs.get(key))} |")
    lines += ["", "Attempts: " + " · ".join(f"[{n}]({run_url}/attempts/{n})" for n in range(1, attempt + 1)), "",
              "A simulator result is not a result on a physical iPhone. iOS 18.0 itself was not tested; "
              "the oldest simulator here is 18.5."]
    if verdict == "INCOMPLETE" and all(c in INFRASTRUCTURE | {"verified"} for c, _, _ in rows.values()):
        lines.append(f"\nOnly infrastructure was missing. Attempt {attempt} of {MAX_ATTEMPTS}.")
    return "\n".join(lines) + "\n"


def listed_jobs(repository, run, attempt):
    done = subprocess.run(["gh", "api", f"repos/{repository}/actions/runs/{run}/attempts/{attempt}/jobs?per_page=100"],
                          capture_output=True, text=True)
    if done.returncode != 0:
        print("::warning::the list of jobs could not be read:", done.stderr.strip()[-200:])
        return {}
    by_name = {j["name"]: j for j in json.loads(done.stdout)["jobs"]}
    names = {"linux": "Build & Test (Linux)", "ios18": "Build & Test (iOS 18)", "ios26": "Build & Test (iOS 26)"}
    return {k: by_name[n] for k, n in names.items() if n in by_name}


def main():
    v = os.environ
    commit, attempt = v["COMMIT"], int(v["GITHUB_RUN_ATTEMPT"])
    jobs = listed_jobs(v["GITHUB_REPOSITORY"], v["GITHUB_RUN_ID"], attempt)
    verdict, reasons, rows = decide(commit, json.loads(v["NEEDS"]), jobs, attempt, v.get("EXPECTED_TESTS"))
    text = report(commit, verdict, reasons, rows, jobs, attempt,
                  f"{v['GITHUB_SERVER_URL']}/{v['GITHUB_REPOSITORY']}/actions/runs/{v['GITHUB_RUN_ID']}", v["WORKFLOW_COMMIT"])
    print(text)
    with open(v["GITHUB_STEP_SUMMARY"], "a") as f:
        f.write(text)
    if verdict != "VERIFIED":
        print(f"::error title={verdict}::{' / '.join(reasons)[:900]}")
    return 0 if verdict == "VERIFIED" else 1


if __name__ == "__main__":
    sys.exit(main())
