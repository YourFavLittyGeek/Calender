import Foundation
import Domain

/// The backup and exchange format. Occurrence records are listed on their own, so one bad record cannot take its
/// owner with it. Older payloads with records inside their owner are still accepted.
public struct Archive: Codable, Equatable {
    public var formatVersion = 1
    public var categories: [Domain.Category] = []
    public var projects: [Project] = []
    public var tasks: [TaskItem] = []
    public var dependencies: [TaskDependency] = []
    public var routines: [Routine] = []
    public var occurrences: [RecurrenceException] = []
    public init() {}

    public var recordCount: Int {
        categories.count + projects.count + tasks.count + dependencies.count + routines.count + occurrences.count
    }

    /// Fixed order, with occurrence records moved to the top level.
    public func canonical() -> Archive {
        func ordered<T: Identifiable>(_ list: [T]) -> [T] where T.ID == UUID {
            list.map { ($0.id.uuidString, $0) }.sorted { $0.0 < $1.0 }.map(\.1)
        }
        var copy = self
        for index in copy.tasks.indices where !copy.tasks[index].exceptions.isEmpty {
            copy.occurrences += copy.tasks[index].exceptions
            copy.tasks[index].exceptions = []
        }
        for index in copy.routines.indices where !copy.routines[index].exceptions.isEmpty {
            copy.occurrences += copy.routines[index].exceptions
            copy.routines[index].exceptions = []
        }
        copy.categories = ordered(copy.categories)
        copy.projects = ordered(copy.projects)
        copy.tasks = ordered(copy.tasks)
        copy.dependencies = ordered(copy.dependencies)
        copy.routines = ordered(copy.routines)
        copy.occurrences = ordered(copy.occurrences)
        return copy
    }

    /// Occurrence records grouped by owner, in day order.
    public func occurrencesByOwner() -> [UUID: [RecurrenceException]] {
        Dictionary(grouping: occurrences, by: \.ownerID).mapValues { $0.sorted { $0.originalDay < $1.originalDay } }
    }

    /// The same content always gives the same bytes.
    public func canonicalData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return Self.sortingWeekdays(in: try encoder.encode(canonical()))
    }

    /// `RecurrenceRule.weekdays` is a `Set`, so its encoded order varies between runs.
    static func sortingWeekdays(in data: Data) -> Data {
        let bytes = [UInt8](data), key = Array("\"weekdays\":[".utf8)
        var output = Data(capacity: bytes.count), position = 0
        while let found = bytes.position(of: key, from: position), let close = bytes[(found + key.count)...].firstIndex(of: UInt8(ascii: "]")) {
            output.append(contentsOf: bytes[position..<(found + key.count)])
            let numbers = String(decoding: bytes[(found + key.count)..<close], as: UTF8.self)
                .split(separator: ",").compactMap { Int($0) }.sorted()
            output.append(contentsOf: Array(numbers.map(String.init).joined(separator: ",").utf8))
            position = close
        }
        output.append(contentsOf: bytes[position...])
        return output
    }
}

/// Any JSON value, used to keep the original of a rejected record.
public enum JSONValue: Codable, Equatable {
    case null, bool(Bool), number(Decimal), string(String), array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Decimal.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

public struct ImportIssue: Equatable {
    public enum Reason: String {
        case unreadable, legacyTimeZoneRequired, duplicateIdentifier, missingCategory, missingProject, missingParent
        case parentRejected, parentCycle, missingEndpoint, duplicateDependency, dependencyWithinHierarchy
        case dependencyCycle, missingOwner, supersededOccurrence
    }
    public var entity: String
    public var id: UUID?
    public var reason: Reason
    public var detail: String
    /// The record as it was in the file, so that nothing is lost.
    public var original: JSONValue?
}

public struct ImportResult {
    public var archive = Archive()
    public var issues: [ImportIssue] = []
    public var recordsRead = 0
}

/// Reads an archive one record at a time. A bad record is set aside with its reason and original content, and so is
/// every record that cannot stand without it. Cost grows linearly with the archive.
public struct ArchiveImporter {
    public var legacyTimeZone: TimeZone?
    public init(legacyTimeZone: TimeZone? = nil) { self.legacyTimeZone = legacyTimeZone }

    private struct Lenient<Value: Decodable>: Decodable {
        var value: Value?
        var error: Error?
        var raw: JSONValue?
        var hasLegacyInstants = false

        init(from decoder: Decoder) throws {
            if decoder.userInfo[.mayContainLegacy] as? Bool == true {
                raw = try JSONValue(from: decoder)
                hasLegacyInstants = Stored.hasLegacyLocalInstants(try Stored.json(raw))
            }
            do { value = try Value(from: decoder) } catch {
                self.error = error
                raw = try JSONValue(from: decoder)
            }
        }
    }

    private struct Envelope: Decodable {
        var formatVersion: Int
        var categories: [Lenient<Domain.Category>]?
        var projects: [Lenient<Project>]?
        var tasks: [Lenient<TaskItem>]?
        var dependencies: [Lenient<TaskDependency>]?
        var routines: [Lenient<Routine>]?
        var occurrences: [Lenient<RecurrenceException>]?
    }

    public func read(_ data: Data) throws -> ImportResult {
        let decoder = JSONDecoder()
        if let legacyTimeZone { decoder.userInfo[.legacyTimeZone] = legacyTimeZone }
        // Checking each record for old instants is slow, so first see whether the file has any at all.
        decoder.userInfo[.mayContainLegacy] = legacyTimeZone == nil && Self.mayContainLegacyInstants(data)
        let envelope = try decoder.decode(Envelope.self, from: data)
        guard envelope.formatVersion == 1 else { throw CocoaError(.fileReadUnknown) }

        var result = ImportResult()
        func reject(_ entity: String, _ id: UUID?, _ reason: ImportIssue.Reason, _ detail: String = "", _ original: JSONValue? = nil) {
            result.issues.append(ImportIssue(entity: entity, id: id, reason: reason, detail: detail, original: original))
        }
        func reject<T: Identifiable & Encodable>(_ entity: String, _ value: T, _ reason: ImportIssue.Reason, _ detail: String = "") where T.ID == UUID {
            let original = (try? Stored.json(value)).flatMap { try? Stored.decode(JSONValue.self, $0) }
            reject(entity, value.id, reason, detail, original)
        }
        func accept<T: Identifiable & Codable>(_ entity: String, _ list: [Lenient<T>]?) -> [T] where T.ID == UUID {
            var seen: Set<UUID> = []
            var kept: [T] = []
            for item in list ?? [] {
                result.recordsRead += 1
                guard let value = item.value else {
                    reject(entity, nil, .unreadable, "\(item.error!)", item.raw)
                    continue
                }
                if item.hasLegacyInstants { reject(entity, value.id, .legacyTimeZoneRequired, "", item.raw); continue }
                if seen.insert(value.id).inserted { kept.append(value) } else { reject(entity, value, .duplicateIdentifier) }
            }
            return kept
        }

        result.archive.categories = accept("category", envelope.categories)
        let categoryIDs = Set(result.archive.categories.map(\.id))
        func hasCategory(_ id: UUID?) -> Bool { id.map(categoryIDs.contains) ?? true }

        for project in accept("project", envelope.projects) {
            if hasCategory(project.categoryID) { result.archive.projects.append(project) }
            else { reject("project", project, .missingCategory) }
        }
        let projectIDs = Set(result.archive.projects.map(\.id))

        // Tasks: accept from the roots down, so a rejected task also sets aside its subtree.
        let tasks = accept("task", envelope.tasks)
        let allTaskIDs = Set(tasks.map(\.id))
        let children = Dictionary(grouping: tasks.filter { $0.parentTaskID != nil }, by: { $0.parentTaskID! })
        var acceptedTasks: [UUID: TaskItem] = [:]
        var rejectedTasks: Set<UUID> = []
        func visit(_ roots: [TaskItem], parentAccepted: Bool) {
            var queue = roots.map { ($0, parentAccepted) }
            while let (task, parentOK) = queue.popLast() {
                var ok = false
                if !parentOK { reject("task", task, .parentRejected) }
                else if !hasCategory(task.categoryID) { reject("task", task, .missingCategory) }
                else if let id = task.projectID, !projectIDs.contains(id) { reject("task", task, .missingProject) }
                else { ok = true; acceptedTasks[task.id] = task }
                if !ok { rejectedTasks.insert(task.id) }
                queue += (children[task.id] ?? []).map { ($0, ok) }
            }
        }
        visit(tasks.filter { $0.parentTaskID == nil }, parentAccepted: true)
        for task in tasks {
            if let parent = task.parentTaskID, !allTaskIDs.contains(parent) {
                reject("task", task, .missingParent)
                rejectedTasks.insert(task.id)
                visit(children[task.id] ?? [], parentAccepted: false)
            }
        }
        // Anything not reached hangs from a cycle.
        for task in tasks where acceptedTasks[task.id] == nil && !rejectedTasks.contains(task.id) {
            reject("task", task, .parentCycle)
        }
        result.archive.tasks = tasks.filter { acceptedTasks[$0.id] != nil }

        func isAncestor(_ ancestor: UUID, of id: UUID) -> Bool {
            var current = acceptedTasks[id]?.parentTaskID
            while let step = current {
                if step == ancestor { return true }
                current = acceptedTasks[step]?.parentTaskID
            }
            return false
        }
        struct Pair: Hashable { var from: UUID; var to: UUID }
        var pairs: Set<Pair> = []
        var candidates: [TaskDependency] = []
        for dependency in accept("dependency", envelope.dependencies) {
            let (from, to) = (dependency.taskID, dependency.dependsOnTaskID)
            if acceptedTasks[from] == nil || acceptedTasks[to] == nil { reject("dependency", dependency, .missingEndpoint) }
            else if !pairs.insert(Pair(from: from, to: to)).inserted { reject("dependency", dependency, .duplicateDependency) }
            else if isAncestor(from, of: to) || isAncestor(to, of: from) { reject("dependency", dependency, .dependencyWithinHierarchy) }
            else { candidates.append(dependency) }
        }
        let suspects = Self.nodesOnOrBehindCycles(candidates)
        var graph: [UUID: [UUID]] = [:]
        for dependency in candidates {
            if suspects.contains(dependency.taskID), suspects.contains(dependency.dependsOnTaskID),
               Self.isReachable(dependency.taskID, from: dependency.dependsOnTaskID, in: graph) {
                reject("dependency", dependency, .dependencyCycle)
            } else {
                graph[dependency.taskID, default: []].append(dependency.dependsOnTaskID)
                result.archive.dependencies.append(dependency)
            }
        }

        for routine in accept("routine", envelope.routines) {
            if hasCategory(routine.categoryID) { result.archive.routines.append(routine) }
            else { reject("routine", routine, .missingCategory) }
        }

        // Occurrence records, including those inside older owners. The recurrence engine honors the last one for a day.
        var records = accept("occurrence", envelope.occurrences)
        for index in result.archive.tasks.indices {
            records += result.archive.tasks[index].exceptions
            result.recordsRead += result.archive.tasks[index].exceptions.count
            result.archive.tasks[index].exceptions = []
        }
        for index in result.archive.routines.indices {
            records += result.archive.routines[index].exceptions
            result.recordsRead += result.archive.routines[index].exceptions.count
            result.archive.routines[index].exceptions = []
        }
        let owners = Set(acceptedTasks.keys).union(result.archive.routines.map(\.id))
        struct Key: Hashable { var owner: UUID; var day: LocalDay }
        var usedKeys: Set<Key> = [], usedIDs: Set<UUID> = []
        for record in records.reversed() {
            if !owners.contains(record.ownerID) { reject("occurrence", record, .missingOwner) }
            else if usedIDs.contains(record.id) { reject("occurrence", record, .duplicateIdentifier) }
            else if !usedKeys.insert(Key(owner: record.ownerID, day: record.originalDay)).inserted { reject("occurrence", record, .supersededOccurrence) }
            else { usedIDs.insert(record.id); result.archive.occurrences.append(record) }
        }
        result.archive = result.archive.canonical()
        return result
    }

    static func mayContainLegacyInstants(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        if ["\"originalDate\"", "\"overrideDate\"", "\"startDate\""].contains(where: { bytes.position(of: Array($0.utf8), from: 0) != nil }) { return true }
        let key = Array("\"isAllDay\"".utf8), dueDate = Array("\"dueDate\"".utf8), filler = Set(" \n\r\t:".utf8)
        var position = 0
        while let found = bytes.position(of: key, from: position) {
            position = found + key.count
            // An all-day deadline with an instant, rather than a day.
            guard bytes[position...].first(where: { !filler.contains($0) }) == UInt8(ascii: "t") else { continue }
            let start = bytes[..<found].lastIndex(of: UInt8(ascii: "{")) ?? 0
            let end = bytes[position...].firstIndex(of: UInt8(ascii: "}")) ?? bytes.count
            if Array(bytes[start..<end]).position(of: dueDate, from: 0) != nil { return true }
        }
        return false
    }

    private static func nodesOnOrBehindCycles(_ edges: [TaskDependency]) -> Set<UUID> {
        var remaining: [UUID: Int] = [:], incoming: [UUID: [UUID]] = [:]
        for edge in edges {
            remaining[edge.taskID, default: 0] += 1
            remaining[edge.dependsOnTaskID, default: 0] += 0
            incoming[edge.dependsOnTaskID, default: []].append(edge.taskID)
        }
        var ready = remaining.filter { $0.value == 0 }.map(\.key)
        while let node = ready.popLast() {
            remaining[node] = nil
            for source in incoming[node] ?? [] {
                remaining[source]! -= 1
                if remaining[source] == 0 { ready.append(source) }
            }
        }
        return Set(remaining.keys)
    }

    private static func isReachable(_ target: UUID, from start: UUID, in graph: [UUID: [UUID]]) -> Bool {
        var visited: Set<UUID> = [], stack = [start]
        while let node = stack.popLast() {
            if node == target { return true }
            if visited.insert(node).inserted { stack += graph[node] ?? [] }
        }
        return false
    }
}

extension CodingUserInfoKey {
    static let mayContainLegacy = CodingUserInfoKey(rawValue: "eval.mayContainLegacy")!
}

extension Array where Element == UInt8 {
    /// `Data.range(of:)` copies all of the data on every call on Linux, so searching repeatedly with it is far too slow.
    func position(of pattern: [UInt8], from start: Int) -> Int? {
        withUnsafeBufferPointer { bytes in
            guard bytes.count >= pattern.count else { return nil }
            for index in stride(from: start, through: bytes.count - pattern.count, by: 1) where bytes[index] == pattern[0] {
                if pattern.indices.allSatisfy({ bytes[index + $0] == pattern[$0] }) { return index }
            }
            return nil
        }
    }
}
