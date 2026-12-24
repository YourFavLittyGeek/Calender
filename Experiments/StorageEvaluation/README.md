# Storage evaluation (throwaway)

Compares SwiftData and GRDB behind one protocol, for the Phase 2 storage decision. **Not part of the app, and never merged.** Results and conclusions are in [`docs/phase-2-storage-evaluation-report.md`](../../docs/phase-2-storage-evaluation-report.md).

## Run it

SwiftData needs macOS 15 or later and Xcode 16.3 or later. GRDB also runs on Linux with Swift 6.1 or later and `libsqlite3-dev`.

```sh
cd Experiments/StorageEvaluation
swift build -c release
mkdir -p out
E=.build/release/storage-eval

$E reliability swiftdata heavy out/reliability-swiftdata.tsv
$E reliability grdb heavy out/reliability-grdb.tsv
$E bench swiftdata heavy out/bench-swiftdata.csv
$E bench grdb heavy out/bench-grdb.csv
```

- Sizes are `typical`, `heavy` and `stress`. The data is synthetic and the same on every run.
- A last argument runs only the checks or benchmarks whose names start with it: `... out/r7.tsv R7`.
- `EVAL_SWIFTDATA` selects SwiftData variants: `convert-after`, `file-lock`, `nested-predicate`, `rollback-no-read`, `discard-context`. Use Typical size, for example `EVAL_SWIFTDATA=file-lock $E reliability swiftdata typical out/file-lock.tsv R7`.
- For timings, close other apps, connect power, and do not run two benchmarks at once.
- `bench` writes every run to the CSV and a summary next to it.

Everything is written to the system's temporary directory and removed afterwards, apart from `out`.

## Layout

| Path | Contents |
|---|---|
| `Sources/EvalSupport` | The shared protocol, dataset, archive format, importer, search rules and failure injection |
| `Sources/GRDBCandidate`, `Sources/SwiftDataCandidate` | The two implementations |
| `Sources/storage-eval` | Checks, benchmarks, and the worker processes they start and kill |

Every check and benchmark runs in its own process, so a crash is recorded as a failure of that check only.
