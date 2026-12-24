import Foundation
import Domain

public struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    public init(_ seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
    public mutating func uuid() -> UUID {
        let (a, b) = (next(), next())
        func byte(_ value: UInt64, _ index: Int) -> UInt8 { UInt8(truncatingIfNeeded: value >> (UInt64(index) * 8)) }
        return UUID(uuid: (
            byte(a, 0), byte(a, 1), byte(a, 2), byte(a, 3), byte(a, 4), byte(a, 5), byte(a, 6) & 0x0F | 0x40, byte(a, 7),
            byte(b, 0) & 0x3F | 0x80, byte(b, 1), byte(b, 2), byte(b, 3), byte(b, 4), byte(b, 5), byte(b, 6), byte(b, 7)
        ))
    }
}

public enum Scale: String, CaseIterable, Sendable {
    case typical, heavy, stress
    var counts: (tasks: Int, projects: Int, depth: Int, dependencies: Int, routines: Int, records: Int, completed: Double) {
        switch self {
        case .typical: return (1_000, 20, 3, 200, 10, 2_000, 0.60)
        case .heavy: return (10_000, 150, 6, 3_000, 40, 40_000, 0.85)
        case .stress: return (100_000, 1_000, 10, 30_000, 100, 300_000, 0.95)
        }
    }
}

/// Synthetic data. The same scale and seed always give the same archive.
public struct Dataset {
    public var archive = Archive()
    /// Holds a fifth of all tasks.
    public var largestProject = UUID()
    /// Root of an open tree with exactly 200 descendants.
    public var bigTreeRoot = UUID()
    public static let now = Date(timeIntervalSince1970: 1_781_527_500) // 2026-06-15 12:45 UTC
    public static let today = try! LocalDay(year: 2026, month: 6, day: 15)
    public static let queries = ["quarterly budget", "ANÁLISIS", "ميزانية", "预算", "naïve", "🚀", "xq", "re", "ｆｕｌｌ", "no such text"]

    private static let phrases = [
        "Review the quarterly budget", "Résumé draft for Zoë", "análisis de datos", "مراجعة ميزانية المشروع", "预算 审查 会议",
        "Launch 🚀 checklist", "Naive Bayes notes", "naïve estimate", "Call the plumber", "Book train to Köln", "STRASSE cleanup",
        "full width ＦＵＬＬ text", "Relatório anual", "予算を確認する", "Order lab reagents", "Renew passport", "xqz-17 follow up",
        "Clean the kitchen 🧽", "Reconcile invoices", "Prepare slides"
    ]

    public init(_ scale: Scale, seed: UInt64 = 42) throws {
        var random = SeededGenerator(seed)
        let size = scale.counts
        func past(_ days: ClosedRange<Double>) -> Date {
            // Whole milliseconds are not representable exactly in binary, which exercises lossless date storage.
            Self.now.addingTimeInterval(-(Double.random(in: days, using: &random) * 86_400_000).rounded() / 1_000)
        }
        func phrase() -> String { Self.phrases.randomElement(using: &random)! }

        archive.categories = Domain.Category.defaultCategories
        for index in 0..<3 {
            archive.categories.append(try Domain.Category(id: random.uuid(), name: "Custom \(index)", colorHex: "#112233", createdAt: past(1...900), updatedAt: past(0...1)))
        }
        let categoryIDs = archive.categories.map(\.id)

        for index in 0..<size.projects {
            archive.projects.append(try Project(
                id: random.uuid(), title: "\(phrase()) \(index)", summary: phrase(), categoryID: categoryIDs.randomElement(using: &random),
                status: index % 5 == 0 ? .completed : .active, progressMethod: ProjectProgressMethod.allCases.randomElement(using: &random)!,
                manualProgress: 0.1, budgetAmount: index % 3 == 0 ? Decimal(string: index == 0 ? "12345678901234567890.12" : "1234567890.12") : nil, currencyCode: index % 3 == 0 ? "EUR" : nil,
                createdAt: past(1...900), updatedAt: past(0...1)
            ))
        }
        largestProject = archive.projects[0].id

        var roots: [UUID] = [], depths: [Int] = []
        for index in 0..<size.tasks {
            let id = random.uuid()
            let inBigTree = index <= 200
            var parent: Int?
            if index == 0 { bigTreeRoot = id }
            else if inBigTree { repeat { parent = Int.random(in: 0..<index, using: &random) } while depths[parent!] >= size.depth }
            else if Double.random(in: 0..<1, using: &random) < 0.4 {
                let candidate = Int.random(in: max(201, index - 60)..<max(202, index), using: &random)
                if candidate < index, depths[candidate] < size.depth { parent = candidate }
            }
            depths.append(parent.map { depths[$0] + 1 } ?? 0)
            roots.append(parent.map { roots[$0] } ?? id)

            let projectID: UUID?
            if let parent { projectID = archive.tasks[parent].projectID }
            else if inBigTree || Double.random(in: 0..<1, using: &random) < 0.2 { projectID = largestProject }
            else { projectID = Bool.random(using: &random) ? archive.projects.randomElement(using: &random)!.id : nil }

            let completed = !inBigTree && Double.random(in: 0..<1, using: &random) < size.completed
            var notes = ""
            switch Int.random(in: 0..<10, using: &random) {
            case 0..<4: break
            case 4..<9: notes = (0..<Int.random(in: 1...8, using: &random)).map { _ in phrase() }.joined(separator: ". ")
            default: while notes.utf8.count < 4_800 { notes += phrase() + ". " }
            }
            var deadline: Deadline?
            switch Int.random(in: 0..<4, using: &random) {
            case 0: deadline = Deadline(due: .day(Self.today.adding(days: Int.random(in: completed ? -800...0 : -20...200, using: &random))), isHard: Bool.random(using: &random))
            case 1: deadline = Deadline(due: .moment(past(completed ? 0...800 : -200...20)))
            default: break
            }
            let recurring = !inBigTree && index % 40 == 0
            archive.tasks.append(try TaskItem(
                id: id, title: "\(phrase()) \(index)", notes: notes, status: completed ? .completed : (index % 9 == 0 ? .inProgress : .todo),
                priority: Priority(rawValue: [0, 0, 1, 1, 1, 1, 2, 2, 3].randomElement(using: &random)!)!,
                categoryID: categoryIDs.randomElement(using: &random), projectID: projectID, parentTaskID: parent.map { archive.tasks[$0].id },
                deadline: deadline, estimatedDuration: Bool.random(using: &random) ? Double(Int.random(in: 1...16, using: &random)) * 900 : nil,
                recurrenceRule: recurring ? RecurrenceRule(frequency: .weekly) : nil,
                recurrenceStart: recurring ? try LocalDateTime(day: Self.today.adding(days: -700), hour: 9) : nil,
                attachments: index % 50 == 0 ? [AttachmentReference(id: random.uuid(), fileName: "scan.pdf", byteSize: 1_024, createdAt: past(1...300))] : [],
                sensitivity: index % 30 == 0 ? .sensitive : .standard, sortOrder: index,
                completedAt: completed ? past(1...700) : nil, archivedAt: completed && index % 3 != 0 ? past(0...1) : nil,
                createdAt: past(700...900), updatedAt: past(0...1)
            ))
        }

        // Always pointing at an earlier task in another tree, so there can be no cycle.
        struct Pair: Hashable { var from: Int; var to: Int }
        var used: Set<Pair> = []
        while archive.dependencies.count < size.dependencies {
            let from = Int.random(in: 1..<size.tasks, using: &random)
            let to = Int.random(in: max(0, from - 500)..<from, using: &random)
            guard roots[from] != roots[to], used.insert(Pair(from: from, to: to)).inserted else { continue }
            archive.dependencies.append(try TaskDependency(id: random.uuid(), taskID: archive.tasks[from].id, dependsOnTaskID: archive.tasks[to].id, createdAt: past(1...900)))
        }

        let recurringTasks = archive.tasks.filter { $0.recurrenceRule != nil }
        let recordsPerRoutine = (size.records - recurringTasks.count) / size.routines
        for index in 0..<size.routines {
            let start = try LocalDateTime(day: Self.today.adding(days: -recordsPerRoutine), hour: [0, 2, 9, 23][index % 4], minute: 30)
            let last = Self.today.adding(days: 90)
            let rule: RecurrenceRule
            switch index % 4 {
            case 0: rule = RecurrenceRule(frequency: .daily)
            case 1: rule = RecurrenceRule(frequency: .daily, end: .onDay(last))
            case 2: rule = RecurrenceRule(frequency: .daily, end: .legacyInstant(last.start(in: TimeZone(identifier: "America/New_York")!)))
            default: rule = RecurrenceRule(frequency: .selectedWeekdays, weekdays: [.monday, .wednesday, .friday, .sunday])
            }
            let routine = try Routine(
                id: random.uuid(), title: "\(phrase()) \(index)", categoryID: categoryIDs.randomElement(using: &random), recurrenceRule: rule,
                estimatedDuration: 900, start: start, completionHistory: index % 5 == 0 ? (0..<10).map { _ in past(0...30) }.sorted() : [],
                createdAt: past(700...900), updatedAt: past(0...1)
            )
            archive.routines.append(routine)
            for offset in 0..<recordsPerRoutine {
                let day = start.day.adding(days: offset)
                let kind: RecurrenceExceptionKind = offset % 11 == 0 ? .skipped : (offset % 7 == 0 ? .rescheduled : .completed)
                archive.occurrences.append(RecurrenceException(
                    id: random.uuid(), ownerID: routine.id, originalDay: day, kind: kind,
                    overrideStart: kind == .rescheduled ? try LocalDateTime(day: day.adding(days: 1), hour: 23, minute: 45) : nil,
                    completedAt: kind == .completed ? past(0...700) : nil, note: offset % 100 == 0 ? phrase() : nil
                ))
            }
        }
        for task in recurringTasks {
            archive.occurrences.append(RecurrenceException(id: random.uuid(), ownerID: task.id, originalDay: Self.today.adding(days: -7), kind: .completed, completedAt: past(6...7)))
        }
        archive = archive.canonical()
    }
}
