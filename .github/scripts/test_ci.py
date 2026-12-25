"""Checks that nothing except complete evidence is called verified. Run: python3 -m unittest"""
import copy
import json
import os
import subprocess
import tempfile
import unittest
from unittest import mock

import ios_verify
import summary

C = "a" * 40


def good():
    def ios(xcode, sdk, device):
        run = lambda z: {"zone": z, "total": 3, "passed": 3, "failed": 0, "skipped": 0, "names": "n",
                         "device": device, "platform": "iOS Simulator", "os": sdk}
        return {"class": "verified", "commit": C, "xcode": xcode, "sdk": sdk, "binary": [f"IOS 18.0 {sdk}"],
                "build": "passed", "runs": [run("UTC"), run("America/New_York")]}
    return {"linux": {"class": "verified", "commit": C, "runs": [
                {"zone": z, "total": 3, "passed": 3, "failed": 0, "skipped": 0, "names": "n"} for z in ("UTC", "Asia/Tokyo")]},
            "ios18": ios("Xcode 16.4 Build version 16F6", "18.5", "iPhone 16"),
            "ios26": ios("Xcode 26.3 Build version 17C529", "26.2", "iPhone 17")}


def verdict(evidence, results=None, jobs=None, attempt=1, commit=C, expected=None):
    needs = {k: {"result": (results or {}).get(k, "success"), "outputs": {"evidence": json.dumps(e)} if e else {}}
             for k, e in evidence.items()}
    listed = {k: {"steps": [{"conclusion": "success"}]} for k in evidence}
    listed.update(jobs or {})
    v, reasons, rows = summary.decide(commit, needs, listed, attempt, expected)
    summary.report(commit, v, reasons, rows, listed, attempt, "u", "w")
    return v, {k: r[0] for k, r in rows.items()}


class Summary(unittest.TestCase):
    def test_complete_evidence(self):
        self.assertEqual(verdict(good())[0], "VERIFIED")
        self.assertEqual(verdict(good(), attempt=3, expected="3")[0], "VERIFIED")

    def test_no_runner(self):
        for result in ("abandoned", "cancelled"):
            v, rows = verdict({**good(), "ios18": None}, {"ios18": result}, {"ios18": {"steps": []}})
            self.assertEqual((v, rows["ios18"]), ("INCOMPLETE", "infrastructure-unavailable"))

    def test_cancelled_after_start(self):
        v, rows = verdict({**good(), "ios26": None}, {"ios26": "cancelled"})
        self.assertEqual((v, rows["ios26"]), ("INCOMPLETE", "stopped"))

    def test_failure_without_evidence(self):
        for step, want in (("failure", "configuration-error"), ("cancelled", "stopped")):
            v, rows = verdict({**good(), "ios26": None}, {"ios26": "failure"}, {"ios26": {"steps": [{"conclusion": step}]}})
            self.assertEqual((v, rows["ios26"]), ("INCOMPLETE", want))

    def test_classes_from_the_job(self):
        for kind, want in (("build-failure", "FAILED"), ("test-failure", "FAILED"),
                           ("simulator-unavailable", "INCOMPLETE"), ("configuration-error", "INCOMPLETE")):
            for key in ("linux", "ios18", "ios26"):
                e = good()
                e[key]["class"] = kind
                v, rows = verdict(e, {key: "failure"})
                self.assertEqual((v, rows[key]), (want, kind))
                self.assertNotEqual(verdict(e)[0], "VERIFIED", "a green job with a bad class")

    def test_anything_missing_or_different(self):
        changes = [lambda e: e.pop("ios18"), lambda e: e.update(ios26=None),
                   lambda e: e["ios18"].update(commit="b" * 40), lambda e: e["linux"].update(commit=""),
                   lambda e: e["ios18"].update(xcode="Xcode 26.3 x"), lambda e: e["ios18"].update(sdk="26.2"),
                   lambda e: e["ios18"].update(binary=["IOS 26.0 18.5"]), lambda e: e["ios18"].update(build="no"),
                   lambda e: e["ios18"]["runs"].pop(), lambda e: e["ios18"].update(runs=[]),
                   lambda e: e["ios26"]["runs"][1].update(os="26.1"), lambda e: e["ios26"]["runs"][1].update(names="m")]
        for key in ("linux", "ios18", "ios26"):
            for bad in ({"passed": 2}, {"failed": 1}, {"skipped": 1}, {"total": 0, "passed": 0}, {"total": 2, "passed": 2}):
                changes.append(lambda e, key=key, bad=bad: e[key]["runs"][0].update(bad))
        for i, change in enumerate(changes):
            e = copy.deepcopy(good())
            change(e)
            self.assertNotEqual(verdict(e)[0], "VERIFIED", i)

    def test_results_other_than_success(self):
        for key in ("linux", "ios18", "ios26"):
            for result in ("failure", "cancelled", "abandoned", "skipped", "missing", "something new"):
                self.assertNotEqual(verdict(good(), {key: result})[0], "VERIFIED")

    def test_limits(self):
        self.assertEqual(verdict(good(), attempt=4)[0], "INCOMPLETE")
        self.assertEqual(verdict(good(), expected="171")[0], "INCOMPLETE")
        self.assertEqual(verdict(good(), commit="aaaaaaa")[0], "INCOMPLETE")


class LinuxEvidence(unittest.TestCase):
    def test_classes(self):
        for outcomes, want in (("success success success success success", "verified"), ("failure skipped skipped skipped skipped", "configuration-error"),
                               ("success failure skipped skipped skipped", "build-failure"), ("success success failure skipped skipped", "test-failure"),
                               ("success success success failure skipped", "test-failure"), ("success cancelled skipped skipped skipped", "stopped"),
                               ("success success cancelled skipped skipped", "stopped"),
                               ("success success success success failure", "test-failure")):
            commit = subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
            done = subprocess.run(["bash", "linux_evidence.sh", commit, *outcomes.split()], capture_output=True, text=True,
                                  env={"PATH": os.environ["PATH"], "RUNNER_TEMP": "/nowhere", "GITHUB_OUTPUT": "/dev/null"})
            self.assertEqual(json.loads(done.stdout.removeprefix("evidence="))["class"], want, outcomes)

    def test_both_packages_are_counted_with_the_same_names_as_on_ios(self):
        def log(package, *tests):
            passed = "".join(f"Test Case '{t}' started at x\nTest Case '{t}' passed (0.1 seconds)\n" for t in tests)
            count = f"Executed {len(tests)} tests, with 0 failures (0 unexpected)\n"
            return f"PACKAGE {package}\n{passed}Test Suite 'A' passed at x\n\t {count}Test Suite 'All tests' passed at x\n\t {count}"
        with tempfile.TemporaryDirectory() as folder:
            for zone in ("utc", "tokyo"):
                with open(f"{folder}/{zone}.log", "w") as f:
                    f.write(log("Core", "A.testX", "A.testY") + log("Persistence", "A.testX", "B.testZ", "B.testW"))
            commit = subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
            done = subprocess.run(["bash", "linux_evidence.sh", commit, *["success"] * 5], capture_output=True, text=True,
                                  env={"PATH": os.environ["PATH"], "RUNNER_TEMP": folder, "GITHUB_OUTPUT": "/dev/null"})
        names = ["Core/A.testX", "Core/A.testY", "Persistence/A.testX", "Persistence/B.testZ", "Persistence/B.testW"]
        for run in json.loads(done.stdout.removeprefix("evidence="))["runs"]:
            self.assertEqual((run["total"], run["passed"], run["failed"], run["skipped"]), (5, 5, 0, 0))
            self.assertEqual(run["names"], ios_verify.digest(names))


class Fake:
    """Stands in for git and Apple's tools."""

    def __init__(self, **wrong):
        self.w = wrong

    def out(self, *c, check=True):
        w, line = self.w, " ".join(c)
        if line == "git rev-parse HEAD":
            return w.get("head", C)
        if line.startswith("git status"):
            return w.get("dirty", "")
        if line == "xcodebuild -version":
            return w.get("xcode", "Xcode 16.4\nBuild version 16F6")
        if "swift --version" in line:
            return "Apple Swift version 6.1.2"
        if "--show-sdk-version" in line:
            return w.get("sdk", "18.5")
        if "simctl list" in line:
            return json.dumps({"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-18-5": [
                {"name": w.get("device", "iPhone 16"), "udid": "U"}]}})
        if "vtool" in line:
            return f"  platform IOS\n    minos {w.get('minos', '18.0')}\n      sdk 18.5"
        failed = w.get("failed", 0)
        if "test-results summary" in line:
            return json.dumps({"totalTestCount": w.get("total", 2), "passedTests": 2 - failed, "failedTests": failed,
                               "skippedTests": 0, "result": "Failed" if failed else "Passed",
                               "testFailures": [{"testIdentifierString": "A/testX()"}] * failed,
                               "devicesAndConfigurations": [{"device": {"deviceName": "d", "modelName": "iPhone 16",
                                                                        "platform": "iOS Simulator", "osVersion": "18.5"}}]})
        if "test-results tests" in line:
            return json.dumps({"testNodes": [{"nodeType": "Unit test bundle", "children": [
                {"nodeType": "Test Case", "nodeIdentifier": f"A/{n}()"} for n in ("testX", "testY")]}]})
        raise AssertionError(line)

    def stream(self, c, env=None):
        for step in ("build", "build-for-testing", "test-without-building"):
            if step in c and step in self.w:
                return 65, [(0, self.w[step])]
        return int("test-without-building" in c and self.w.get("failed", 0) > 0), [(0, "")]


def leg(**wrong):
    fake, arguments = Fake(**wrong), ("--source . --commit " + C + " --xcode 16.4 --sdk 18.5 --runtime 18.5 --zones UTC").split()
    shown = []
    with mock.patch.multiple(ios_verify, out=fake.out, stream=fake.stream, boot=wrong.get("boot", lambda u: 1),
                             print=lambda *a, **k: shown.append(a), create=True), \
            mock.patch("os.path.exists", lambda p: "crash" not in wrong), mock.patch("os.chdir"), mock.patch("os.makedirs"), \
            mock.patch("glob.glob", lambda p: ["x.o"]), mock.patch.dict("os.environ", {"GITHUB_OUTPUT": ""}), \
            mock.patch("sys.argv", ["x", *arguments, "--device", "iPhone 16", "--results", "r"]):
        code = ios_verify.main()
    e = json.loads(next(a[1] for a in shown if a[0] == "EVIDENCE"))
    assert (code == 0) == (e["class"] == "verified")
    return e


class Leg(unittest.TestCase):
    def test_passes(self):
        e = leg()
        self.assertEqual((e["class"], e["runs"][0]["names"]), ("verified", ios_verify.digest([f"{p}/A.{t}" for p in ("Core", "Persistence") for t in ("testX", "testY")])))

    def test_classes(self):
        def no_boot(_):
            raise ios_verify.Stop("simulator-unavailable", "")
        for wrong, want in [
            ({"head": "b" * 40}, "configuration-error"), ({"dirty": " M x"}, "configuration-error"),
            ({"xcode": "Xcode 26.3"}, "configuration-error"), ({"sdk": "26.2"}, "configuration-error"),
            ({"device": "iPhone 99"}, "simulator-unavailable"), ({"boot": no_boot}, "simulator-unavailable"),
            ({"minos": "26.0"}, "build-failure"),
            ({"build": "/a/B.swift:1:2: error: cannot find 'x'"}, "build-failure"),
            ({"build-for-testing": "xcodebuild: error: Unable to find a destination matching"}, "simulator-unavailable"),
            ({"failed": 1}, "test-failure"), ({"total": 0}, "test-failure"),
            ({"crash": 1, "test-without-building": "error: crashed"}, "test-failure"),
        ]:
            self.assertEqual(leg(**wrong)["class"], want, wrong)

    def test_zone_is_read_from_the_log(self):
        line = "Test Suite 'All tests' started at 1969-12-31 19:00:01.123."
        self.assertEqual(ios_verify.observed_offset([(1.5, line)]), -300)


if __name__ == "__main__":
    unittest.main()
