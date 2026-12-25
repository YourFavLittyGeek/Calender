# Storage evaluation (throwaway)

Compares SwiftData and GRDB behind one protocol, for the Phase 2 storage decision. **Not part of the app, and never merged.** Results and conclusions are in [`docs/phase-2-storage-evaluation-report.md`](../../docs/phase-2-storage-evaluation-report.md).

## Run it on your Mac

You need macOS 15 or later, Xcode 16.3 or later, and about 10 GB of free space.

```sh
git clone --branch phase-2/storage-evaluation https://github.com/YourFavLittyGeek/Calender.git
cd Calender/Experiments/StorageEvaluation
./run-on-mac.sh --quick     # first, to check that everything works
./run-on-mac.sh --purge     # the full run
```

Connect power and close other apps first. The full run may take hours, mostly SwiftData, and keeps the Mac awake. `--purge` empties the disk cache before each cold start and asks for your password; leave it out if you prefer. **Some SwiftData checks are expected to fail or crash**, and the run continues.

At the end it prints the path of one `.tar.gz` file with every result and the versions of macOS, Xcode, Swift, SQLite and GRDB. It records no serial number, computer name or user name.

## Run parts by hand

GRDB also runs on Linux with Swift 6.1 or later and `libsqlite3-dev`.

```sh
swift build -c release
mkdir -p out
E=.build/release/storage-eval
$E reliability grdb heavy out/reliability-grdb.tsv
$E bench swiftdata heavy out/bench-swiftdata.csv
python3 schema/test_schema.py
```

- Sizes are `typical`, `heavy` and `stress`. The data is synthetic and the same on every run.
- A last argument runs only the checks or benchmarks whose names start with it: `... out/r7.tsv R7`.
- `EVAL_SWIFTDATA` selects SwiftData variants: `convert-after`, `file-lock`, `nested-predicate`, `rollback-no-read`, `discard-context`. Use Typical size, for example `EVAL_SWIFTDATA=file-lock $E reliability swiftdata typical out/file-lock.tsv R7`.
- `EVAL_GRDB` turns off parts of the opening design: `no-lock`, `no-refresh`.
- For timings, close other apps, connect power, and do not run two benchmarks at once.
- `bench` writes every run to the CSV and a summary next to it.

Everything is written to the system's temporary directory and removed afterwards, apart from `out`.

## Layout

| Path | Contents |
|---|---|
| `Sources/EvalSupport` | The shared protocol, dataset, archive format, importer, search rules and failure injection |
| `Sources/GRDBCandidate`, `Sources/SwiftDataCandidate` | The two implementations |
| `schema` | The proposed production schema, reference operations and their tests |
| `tools/fts_schema_race.py` | The SQLite bug in plain SQL |
| `Sources/storage-eval` | Checks, benchmarks, and the worker processes they start and kill |

Every check and benchmark runs in its own process, so a crash is recorded as a failure of that check only.
