#!/usr/bin/env bash
# Describes what the Linux job did, as one line of JSON for the summary job.
# Arguments: requested commit, outcome of the source check, of the build, of each test run.
set -uo pipefail
want=$1; source=$2; build=$3; utc=$4; tokyo=$5
class=verified
[ "$tokyo" = success ] || class=test-failure
[ "$utc" = success ] || class=test-failure
[ "$build" = success ] || class=build-failure
[ "$source" = success ] || class=configuration-error
case " $source $build $utc $tokyo " in *" cancelled "*) class=stopped ;; esac

run() { # zone, log
    local names total failed skipped
    names=$(grep -oE "^Test Case '[^']+' passed" "$2" 2>/dev/null | sed "s/^Test Case '//; s/' passed$//" | LC_ALL=C sort)
    total=$(grep -oE 'Executed [0-9]+ tests?' "$2" 2>/dev/null | tail -1 | grep -oE '[0-9]+')
    failed=$(grep -oE '[0-9]+ failures?' "$2" 2>/dev/null | tail -1 | grep -oE '[0-9]+')
    skipped=$(grep -cE "^Test Case '[^']+' skipped" "$2" 2>/dev/null)
    printf '{"zone":"%s","total":%s,"passed":%s,"failed":%s,"skipped":%s,"names":"%s"}' "$1" "${total:-0}" \
        "$(printf '%s' "$names" | grep -c .)" "${failed:-0}" "${skipped:-0}" "$(printf '%s' "$names" | sha256sum | cut -c1-16)"
}
commit=$(git -c safe.directory='*' rev-parse HEAD)
[ "$commit" = "$want" ] || class=configuration-error
swift=$(swift --version 2>/dev/null | head -1 | tr -d '"\\')
echo "evidence={\"class\":\"$class\",\"commit\":\"$commit\",\"swift\":\"$swift\",\"runs\":[$(run UTC "$RUNNER_TEMP/utc.log"),$(run Asia/Tokyo "$RUNNER_TEMP/tokyo.log")]}" | tee -a "$GITHUB_OUTPUT"
