#!/bin/bash
# Runs the whole evaluation on this Mac and packs the results. See README.md.
# Works with the bash that ships with macOS. Installs nothing and changes nothing outside this folder.
set -u
cd "$(dirname "$0")" || exit 1

scale=heavy; label=local-mac; purge=0; parts="schema bench variants reliability"
usage() {
    cat <<'T'
Usage: ./run-on-mac.sh [--quick] [--purge] [--stress] [--only "PARTS"] [--label NAME]
  --quick   Small dataset, to check that everything works
  --purge   Also empty the disk cache before each cold start. Asks for your password
  --stress  Add the 100,000-task benchmark. SwiftData may take hours
  --only    Any of: schema bench variants reliability
T
    exit "${1:-0}"
}
while [ $# -gt 0 ]; do
    case "$1" in
        --quick) scale=typical ;;
        --purge) purge=1 ;;
        --stress) parts="$parts stress" ;;
        --only) parts="${2:-}"; shift ;;
        --label) label="${2:-}"; shift ;;
        -h|--help) usage ;;
        *) usage 64 ;;
    esac
    shift
done
[ "$(uname)" = Darwin ] || { echo "This script needs a Mac."; exit 1; }
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || { echo "macOS 15 or later is needed."; exit 1; }
xcrun --find swift >/dev/null 2>&1 || { echo "Xcode 16.3 or later is needed."; exit 1; }

out="out/$label-$scale-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$out" || exit 1
tool=.build/release/storage-eval
has() { case " $parts " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
state() { echo "$1: $(pmset -g batt | head -1); $(pmset -g therm 2>/dev/null | grep -i 'CPU_Speed_Limit' | tr -s ' \t' ' ')" | tee -a "$out/power.txt"; }

echo "== Building"
swift build -c release > out/build.txt 2>&1 || { tail -20 out/build.txt; exit 1; }
{
    # No serial number, computer name or user name is recorded.
    echo "Run label: $label"
    echo "Started: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "Dataset: $scale; parts: $parts; disk cache emptied: $purge"
    echo "Commit: $(git rev-parse HEAD 2>/dev/null) $(git diff --quiet HEAD -- . 2>/dev/null || echo '(with local changes)')"
    echo "macOS: $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
    echo "Chip: $(sysctl -n machdep.cpu.brand_string); cores: $(sysctl -n hw.ncpu); memory: $(($(sysctl -n hw.memsize) / 1073741824)) GB; virtual machine: $(sysctl -n kern.hv_vmm_present 2>/dev/null)"
    echo "Xcode: $(xcodebuild -version 2>/dev/null | tr '\n' ' ')"
    echo "Swift: $(swift --version 2>&1 | grep -i 'swift version')"
    $tool versions
    echo "GRDB: $(grep '"version"' Package.resolved | tr -d ' ",')"
    echo "Low power mode: $(pmset -g | awk '/lowpowermode/ {print $2}')"
} 2>&1 | tee "$out/environment.txt"

if [ $purge = 1 ]; then
    echo "Emptying the disk cache needs your password:"
    sudo -v || exit 1
    ( while kill -0 $$ 2>/dev/null; do sudo -n true; sleep 50; done ) 2>/dev/null &
    keeper=$!
    trap 'kill $keeper 2>/dev/null' EXIT
fi
# Keeps the Mac awake for as long as this script runs.
caffeinate -i -w $$ &

if has schema; then
    echo "== Proposed schema"
    /usr/bin/python3 schema/test_schema.py 2>&1 | tee "$out/schema.txt"
fi

# Benchmarks go first, while the Mac is cool. The two candidates never run at the same time.
if has bench; then
    for candidate in grdb swiftdata; do
        echo "== Benchmarks: $candidate"
        state "before $candidate"
        EVAL_PURGE=$purge $tool bench $candidate $scale "$out/bench-$candidate-$scale.csv" 2>&1 | tee "$out/bench-$candidate-$scale.log"
        state "after $candidate"
        sleep 20
    done
fi
if has stress; then
    for candidate in grdb swiftdata; do
        $tool bench $candidate stress "$out/bench-$candidate-stress.csv" 2>&1 | tee "$out/bench-$candidate-stress.log"
    done
fi
if has variants; then
    echo "== Variants. Failures here are findings, not mistakes"
    variant() {
        echo "-- $2: $3"
        if [ "$1" = grdb ]; then export EVAL_GRDB="$2"; else export EVAL_SWIFTDATA="$2"; fi
        $tool reliability "$1" typical "$out/variant-$1-$2-$3.tsv" "$3" | cut -c1-400
        unset EVAL_GRDB EVAL_SWIFTDATA
    }
    variant swiftdata file-lock R7
    variant swiftdata file-lock C
    variant swiftdata file-lock L
    variant swiftdata rollback-no-read R8
    variant swiftdata discard-context R8
    variant swiftdata convert-after R4
    variant grdb no-lock C
    variant grdb no-refresh C
fi
if has reliability; then
    for candidate in grdb swiftdata; do
        echo "== Reliability: $candidate"
        $tool reliability $candidate $scale "$out/reliability-$candidate-$scale.tsv" | cut -c1-400
    done
fi

echo "Finished: $(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$out/environment.txt"
# tar would otherwise store the account name.
tar --uid 0 --gid 0 --uname user --gname user -czf "$out.tar.gz" -C out "$(basename "$out")"
echo
echo "Done. Send this file: $(pwd)/$out.tar.gz"
