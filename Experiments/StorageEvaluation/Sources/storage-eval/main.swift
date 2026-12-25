import Foundation
import Domain
import EvalSupport
import GRDBCandidate
import SwiftDataCandidate

// storage-eval bench <candidate> <scale> <output.csv> [benchmark name]
// storage-eval reliability <candidate> <scale> <output.tsv> [check name]
// storage-eval child ...            (used internally: every check and benchmark runs in its own process)

setvbuf(stdout, nil, _IOLBF, 0)
let arguments = Array(CommandLine.arguments.dropFirst())

func candidate(_ name: String) -> any EvaluationStore.Type {
    switch name.lowercased() {
    case "grdb": return GRDBStore.self
    #if canImport(SwiftData)
    case "swiftdata": return SwiftDataStore.self
    #endif
    default: fatalError("No candidate named \(name) on this platform")
    }
}

do {
    switch arguments.first {
    case "bench": try Bench.run(candidateName: arguments[1], scale: Scale(rawValue: arguments[2])!, output: URL(fileURLWithPath: arguments[3]), only: arguments.count > 4 ? arguments[4] : nil)
    case "reliability":
        try Reliability.run(candidateName: arguments[1], scale: Scale(rawValue: arguments[2])!, output: URL(fileURLWithPath: arguments[3]), only: arguments.count > 4 ? arguments[4] : nil)
    case "versions": print("SQLite used by both candidates: \(try GRDBStore.sqliteVersion())")
    case "child":
        let store = candidate(arguments[2])
        switch arguments[1] {
        case "check": try Reliability.runCheck(arguments[3], store, Scale(rawValue: arguments[4])!)
        case "bench": try Bench.child(store, arguments[3], URL(fileURLWithPath: arguments[4]), runs: Int(arguments[5])!, budget: Double(arguments[6])!)
        default: try Workers.run(arguments[1], store, Array(arguments.dropFirst(3)))
        }
    default: print("See README.md for usage."); exit(64)
    }
} catch {
    print("ERROR\t\(error)")
    exit(1)
}
