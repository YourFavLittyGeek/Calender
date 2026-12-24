import Foundation

struct ChildResult {
    var output: String
    var status: Int32
    var signal: Int32?
    var timedOut: Bool
    var succeeded: Bool { status == 0 && signal == nil && !timedOut }
    var lines: [String] { output.split(separator: "\n").map(String.init) }
    var summary: String {
        if timedOut { return "timed out" }
        if let signal { return "crashed with signal \(signal)" }
        return "exit \(status)"
    }
}

/// A copy of this program running as a separate process. Output goes to a file, so it survives a kill.
final class Child {
    private let process = Process()
    private let outputURL: URL
    private let done = DispatchSemaphore(value: 0)

    init(_ arguments: [String], environment: [String: String] = [:]) throws {
        outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("eval-\(UUID().uuidString).out")
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: outputURL)
        process.executableURL = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["child"] + arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        process.standardOutput = handle
        process.standardError = handle
        process.terminationHandler = { [done] _ in done.signal() }
        try process.run()
    }

    var output: String { (try? Data(contentsOf: outputURL)).map { String(decoding: $0, as: UTF8.self) } ?? "" }
    var isRunning: Bool { process.isRunning }
    func kill() { Foundation.kill(process.processIdentifier, SIGKILL) }

    func wait(timeout: Double = 1_800) -> ChildResult {
        let timedOut = done.wait(timeout: .now() + timeout) == .timedOut
        if timedOut { kill(); done.wait() }
        defer { try? FileManager.default.removeItem(at: outputURL) }
        return ChildResult(
            output: output.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.contains("model version checksum") && !$0.contains("NSManagedObjectModel version checksum") }.joined(separator: "\n"),
            status: process.terminationStatus,
            signal: process.terminationReason == .uncaughtSignal ? process.terminationStatus : nil, timedOut: timedOut
        )
    }

    static func run(_ arguments: [String], environment: [String: String] = [:], timeout: Double = 1_800) throws -> ChildResult {
        try Child(arguments, environment: environment).wait(timeout: timeout)
    }
}

func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("eval-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func withDirectory<T>(_ body: (URL) throws -> T) throws -> T {
    let url = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: url) }
    return try body(url)
}

func copyDirectory(_ source: URL) throws -> URL {
    let target = FileManager.default.temporaryDirectory.appendingPathComponent("eval-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.copyItem(at: source, to: target)
    return target
}

func milliseconds(_ body: () throws -> Void) rethrows -> Double {
    let start = DispatchTime.now().uptimeNanoseconds
    try body()
    return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
}

func peakMemoryMB() -> Double {
    #if os(Linux)
    // getrusage would include the parent's peak here.
    let status = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
    let line = status.split(separator: "\n").first { $0.hasPrefix("VmHWM:") }
    return line.flatMap { Double($0.split(whereSeparator: { " \t".contains($0) })[1]) }.map { $0 / 1_024 } ?? 0
    #else
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Double(usage.ru_maxrss) / 1_048_576
    #endif
}
