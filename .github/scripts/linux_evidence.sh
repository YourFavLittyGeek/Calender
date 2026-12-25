#!/usr/bin/env bash
# Describes what the Linux job did, as one line of JSON for the summary job.
# Arguments: requested commit, outcome of the source check, of the build, of each test run, of the kill check.
set -uo pipefail
want=$1; source=$2; build=$3; utc=$4; tokyo=$5; kills=$6
class=verified
[ "$kills" = success ] || class=test-failure
[ "$tokyo" = success ] || class=test-failure
[ "$utc" = success ] || class=test-failure
[ "$build" = success ] || class=build-failure
[ "$source" = success ] || class=configuration-error
case " $source $build $utc $tokyo $kills " in *" cancelled "*) class=stopped ;; esac

run() { # zone, log
    local names total failed skipped
    # Two packages may have tests with the same name, so each name begins with its package.
    names=$(sed -nE "s/^PACKAGE (.*)/\1/p; s/^Test Case '([^']+)' passed.*/'\1/p" "$2" 2>/dev/null \
        | awk '/^\x27/ { print p "/" substr($0, 2); next } { p = $0 }' | LC_ALL=C sort)
    # The last line of each package counts all its tests.
    total=$(awk '/^PACKAGE /{ s += t; t = 0 } /Executed [0-9]+ test/ { match($0, /Executed [0-9]+/); t = substr($0, RSTART + 9, RLENGTH - 9) } END { print s + t }' "$2" 2>/dev/null)
    failed=$(grep -cE "^Test Case '[^']+' failed" "$2" 2>/dev/null)
    skipped=$(grep -cE "^Test Case '[^']+' skipped" "$2" 2>/dev/null)
    printf '{"zone":"%s","total":%s,"passed":%s,"failed":%s,"skipped":%s,"names":"%s"}' "$1" "${total:-0}" \
        "$(printf '%s' "$names" | grep -c .)" "${failed:-0}" "${skipped:-0}" "$(printf '%s' "$names" | sha256sum | cut -c1-16)"
}
commit=$(git -c safe.directory='*' rev-parse HEAD)
[ "$commit" = "$want" ] || class=configuration-error
swift=$(swift --version 2>/dev/null | head -1 | tr -d '"\\')
echo "evidence={\"class\":\"$class\",\"commit\":\"$commit\",\"swift\":\"$swift\",\"runs\":[$(run UTC "$RUNNER_TEMP/utc.log"),$(run Asia/Tokyo "$RUNNER_TEMP/tokyo.log")]}" | tee -a "$GITHUB_OUTPUT"
