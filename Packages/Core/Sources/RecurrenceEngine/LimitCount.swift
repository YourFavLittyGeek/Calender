/// Which of a rule's days use up one of its series' occurrences, by index in `OccurrenceSequence`.
///
/// Every day does, except those on a pause (`pauses`). `exceptions` overrules both for single days.
struct LimitCount {
    var pauses: [Range<Int>] = []
    var exceptions: [Int: Bool] = [:]

    private func uses(_ index: Int) -> Bool {
        exceptions[index] ?? !pauses.contains { $0.contains(index) }
    }

    /// Calls `body` for each run of days that are all alike, so that a pause of a thousand years costs one step.
    private func forEachRun(from first: Int, _ body: (_ run: Range<Int>, _ uses: Bool) -> Bool) {
        var bounds = Set(pauses.flatMap { [$0.lowerBound, $0.upperBound] })
        for index in exceptions.keys { bounds.formUnion([index, index + 1]) }
        bounds.insert(.max)
        var start = first
        for bound in bounds.sorted() where bound > first {
            guard body(start..<bound, uses(start)) else { return }
            start = bound
        }
    }

    /// The index after the last day, if `count` days from `first` on may be used. `Int.max` if they never run out.
    func end(from first: Int, count: Int) -> Int {
        guard count > 0 else { return first }
        var left = count
        var end = Int.max
        forEachRun(from: first) { run, uses in
            guard uses else { return true }
            if run.count >= left {
                end = run.lowerBound + left
                return false
            }
            left -= run.count
            return true
        }
        return end
    }

    func count(_ range: Range<Int>) -> Int {
        var count = 0
        forEachRun(from: range.lowerBound) { run, uses in
            if uses { count += run.clamped(to: range).count }
            return run.upperBound < range.upperBound
        }
        return count
    }
}
