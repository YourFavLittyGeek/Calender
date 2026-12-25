#!/usr/bin/env python3
"""Builds the packages for iOS and runs their tests in an iPhone simulator.

Every outcome gets a class. Only "verified" is a success:
  configuration-error, simulator-unavailable, build-failure, test-failure, verified
The evidence is written as one line of JSON to $GITHUB_OUTPUT, also after a failure.
"""
import argparse
import datetime
import glob
import hashlib
import json
import os
import re
import subprocess
import sys
import time

# Xcode names the scheme of a package with only one product after the package itself.
PACKAGES = {
    "Core": ("Core-Package", ["Domain", "RecurrenceEngine", "SchedulingEngine", "Application"]),
    "Persistence": ("Persistence", ["Persistence"]),
}
NO_DESTINATION = re.compile(
    r"Unable to find a (device|destination) matching|is not installed\. |Unable to boot|"
    r"Failed to boot|CoreSimulatorService connection|Simulator device failed to (boot|launch)", re.I)


class Stop(Exception):
    def __init__(self, kind, text):
        super().__init__(text)
        self.kind = kind


def out(*command, check=True):
    done = subprocess.run(command, capture_output=True, text=True)
    if check and done.returncode != 0:
        raise Stop("configuration-error", f"{' '.join(command)}: {done.stderr.strip()[-300:]}")
    return done.stdout.strip()


def stream(command, env=None):
    """Runs a command, shows its output and returns it with the time each line arrived."""
    print("$", " ".join(command), flush=True)
    process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                               text=True, errors="replace", env={**os.environ, **(env or {})})
    lines = []
    for line in process.stdout:
        print(line, end="", flush=True)
        lines.append((time.time(), line))
    return process.wait(), lines


def first_errors(lines):
    found = list(dict.fromkeys(l.strip() for _, l in lines if "error:" in l))
    return " | ".join(found[:3])[:600] or "no error line, see the log"


def digest(names):
    """One value for a list of tests, so that Linux and iOS can be compared by name."""
    return hashlib.sha256("\n".join(sorted(names)).encode()).hexdigest()[:16]


def test_names(node):
    if isinstance(node, list):
        return [n for child in node for n in test_names(child)]
    if node.get("nodeType") == "Test Case":
        return [node["nodeIdentifier"].replace("()", "").replace("/", ".")]
    return test_names(node.get("children", []) + node.get("testNodes", []))


def observed_offset(lines):
    """XCTest prints its start in the local time of the test process, which reveals its zone."""
    for arrived, line in lines:
        m = re.search(r"Test Suite '.*' started at (\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)", line)
        if m:
            local = datetime.datetime.strptime(m[1], "%Y-%m-%d %H:%M:%S")
            utc = datetime.datetime.fromtimestamp(arrived, datetime.timezone.utc).replace(tzinfo=None)
            return round((local - utc).total_seconds() / 900) * 15
    return None


def expected_offset(zone):
    from zoneinfo import ZoneInfo
    return int(datetime.datetime.now(ZoneInfo(zone)).utcoffset().total_seconds() / 60)


def check_source(e, commit):
    e["commit"] = out("git", "rev-parse", "HEAD")
    if e["commit"] != commit:
        raise Stop("configuration-error", f"asked for {commit}, but {e['commit']} is checked out")
    if out("git", "status", "--porcelain"):
        raise Stop("configuration-error", "the checkout has changes")


def check_tools(e, a):
    version = out("xcodebuild", "-version")
    e["xcode"] = " ".join(version.split("\n"))
    e["swift"] = out("xcrun", "swift", "--version").split("\n")[0]
    e["sdk"] = out("xcrun", "--sdk", "iphoneos", "--show-sdk-version")
    e["simulator_sdk"] = out("xcrun", "--sdk", "iphonesimulator", "--show-sdk-version")
    if version.split("\n")[0] != f"Xcode {a.xcode}":
        raise Stop("configuration-error", f"Xcode {a.xcode} wanted, found: {e['xcode']}")
    if (e["sdk"], e["simulator_sdk"]) != (a.sdk, a.sdk):
        raise Stop("configuration-error", f"iOS SDK {a.sdk} wanted, found: {e['sdk']}")


def find_simulator(a):
    listed = json.loads(out("xcrun", "simctl", "list", "devices", "available", "-j"))["devices"]
    runtime = f"com.apple.CoreSimulator.SimRuntime.iOS-{a.runtime.replace('.', '-')}"
    for device in listed.get(runtime, []):
        if device["name"] == a.device:
            return device["udid"]
    have = sorted(r.rsplit(".", 1)[-1] for r, d in listed.items() if d and "iOS" in r)
    raise Stop("simulator-unavailable", f"no {a.device} with iOS {a.runtime}. Available: {have}")


def boot(udid):
    """One second try, because starting a simulator says nothing about the code."""
    for attempt in (1, 2):
        subprocess.run(["xcrun", "simctl", "boot", udid])
        try:
            if subprocess.run(["xcrun", "simctl", "bootstatus", udid, "-b"], timeout=420).returncode == 0:
                return attempt
        except subprocess.TimeoutExpired:
            print("the simulator did not start in time", flush=True)
        subprocess.run(["xcrun", "simctl", "shutdown", udid])
    raise Stop("simulator-unavailable", "the simulator did not start in two tries")


def build(kind, package, arguments, work):
    code, lines = stream(["xcodebuild", *arguments, "-scheme", PACKAGES[package][0], "-derivedDataPath", work])
    if code != 0:
        text = "".join(l for _, l in lines)
        compiler = re.search(r"\.swift:\d+:\d+: error:", text)
        if not compiler and NO_DESTINATION.search(text):
            raise Stop("simulator-unavailable", first_errors(lines))
        raise Stop("build-failure", f"{package}, {kind}: {first_errors(lines)}")


def check_minimum(e, works):
    """Reads the system the compiled code was really made for."""
    seen = set()
    for package, (_, modules) in PACKAGES.items():
        for module in modules:
            files = glob.glob(f"{works[package]}/Build/Products/*-iphoneos/{module}.o")
            if len(files) != 1:
                raise Stop("build-failure", f"{module} was not built for iPhone")
            shown = out("xcrun", "vtool", "-show-build", files[0])
            seen.add(tuple(re.search(rf"^\s*{key} (\S+)", shown, re.M)[1] for key in ("platform", "minos", "sdk")))
    e["binary"] = sorted(" ".join(s) for s in seen)
    if e["binary"] != [f"IOS 18.0 {e['sdk']}"]:
        raise Stop("build-failure", f"unexpected target: {e['binary']}")


def run_package(a, udid, zone, package, work):
    """Runs the tests of one package. Returns the result, the names of the tests, and why it failed or nothing."""
    os.chdir(f"../{package}")
    bundle = os.path.join(a.results, f"{package}-{zone.replace('/', '-')}.xcresult")
    code, lines = stream(["xcodebuild", "test-without-building", "-scheme", PACKAGES[package][0],
                          "-destination", f"id={udid}", "-derivedDataPath", work,
                          "-parallel-testing-enabled", "NO", "-resultBundlePath", bundle],
                         {"TEST_RUNNER_TZ": zone})
    read = ["xcrun", "xcresulttool", "get", "test-results"]
    summary = out(*read, "summary", "--path", bundle, check=False) if os.path.exists(bundle) else ""
    where = f"{package}, {zone}"
    if not summary:
        kind = "simulator-unavailable" if NO_DESTINATION.search("".join(l for _, l in lines)) else "test-failure"
        return {"exit": code}, [], (kind, f"{where}: no result was produced. {first_errors(lines)}")
    s = json.loads(summary)
    names = test_names(json.loads(out(*read, "tests", "--path", bundle)))
    device = s["devicesAndConfigurations"][0]["device"]
    r = dict(exit=code, total=s["totalTestCount"], passed=s["passedTests"], failed=s["failedTests"],
             skipped=s["skippedTests"], device=device.get("modelName") or device["deviceName"],
             platform=device["platform"], os=device["osVersion"], offset=observed_offset(lines))
    problem = None
    if code != 0 or s["result"] != "Passed" or s["failedTests"]:
        failures = [f.get("testIdentifierString") or f["testName"] for f in s.get("testFailures", [])]
        problem = "test-failure", f"{where}: {s['failedTests']} failed: {', '.join(failures[:10])}"
    elif s["totalTestCount"] == 0 or s["passedTests"] != s["totalTestCount"] or len(names) != s["totalTestCount"]:
        problem = "test-failure", f"{where}: not every test ran: {r}, {len(names)} names"
    elif r["os"] != a.runtime or r["device"] != a.device or r["platform"] != "iOS Simulator":
        problem = "configuration-error", f"ran on {r['device']}, {r['platform']} {r['os']}"
    return r, [f"{package}/{n}" for n in names], problem


def run_tests(e, a, udid, zone, works):
    """One row of evidence for all packages together. Runs the second package also if the first one fails."""
    found = [run_package(a, udid, zone, package, works[package]) for package in PACKAGES]
    results = [r for r, _, _ in found]
    row = {**results[0], "zone": zone, "expected_offset": expected_offset(zone)}
    for key in ("total", "passed", "failed", "skipped"):
        row[key] = sum(r.get(key, 0) for r in results)
    row["names"] = digest([n for _, names, _ in found for n in names])
    e["runs"].append(row)
    for _, _, problem in found:
        if problem:
            raise Stop(*problem)


def verify(a, e):
    os.makedirs(a.results, exist_ok=True)
    a.results = os.path.abspath(a.results)
    works = {package: os.path.join(a.results, "..", f"derived-{package}") for package in PACKAGES}
    os.chdir(a.source)
    check_source(e, a.commit)
    check_tools(e, a)
    udid = find_simulator(a)
    os.chdir("Packages/Core")
    for package in PACKAGES:
        os.chdir(f"../{package}")
        stream(["xcodebuild", "-list"])
        build("iPhone", package, ["build", "-destination", "generic/platform=iOS", "CODE_SIGNING_ALLOWED=NO"], works[package])
        build("simulator", package, ["build-for-testing", "-destination", f"id={udid}"], works[package])
    check_minimum(e, works)
    e["build"] = "passed"
    e["boot_tries"] = boot(udid)
    for zone in a.zones.split(","):
        run_tests(e, a, udid, zone, works)


def main():
    p = argparse.ArgumentParser()
    for name in ("source", "commit", "xcode", "sdk", "runtime", "device", "zones", "results"):
        p.add_argument("--" + name, required=True)
    a = p.parse_args()
    e = {"class": "verified", "reason": "", "commit": "", "build": "not passed", "runs": [],
         "image": os.environ.get("ImageVersion", "")}
    try:
        verify(a, e)
    except Stop as stop:
        e["class"], e["reason"] = stop.kind, str(stop)
    except Exception as error:  # a defect in this script must not look like a pass
        e["class"], e["reason"] = "configuration-error", f"{type(error).__name__}: {error}"
    line = json.dumps(e)
    print("EVIDENCE", line, flush=True)
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a") as f:
            f.write(f"evidence={line}\n")
    if e["class"] != "verified":
        print(f"::error title={e['class']}::{e['reason'][:900]}".replace("\n", " "))
    return 0 if e["class"] == "verified" else 1


if __name__ == "__main__":
    sys.exit(main())
