import Foundation

/// Validates task dependencies against self-links, duplicates, and directed cycles.
public enum DependencyValidator {
    public static func validateAdding(
        _ newDependency: TaskDependency,
        to existing: [TaskDependency]
    ) throws {
        if newDependency.taskID == newDependency.dependsOnTaskID {
            throw DomainError.selfDependency(taskID: newDependency.taskID)
        }
        if existing.contains(where: {
            $0.taskID == newDependency.taskID && $0.dependsOnTaskID == newDependency.dependsOnTaskID
        }) {
            throw DomainError.duplicateDependency(
                taskID: newDependency.taskID,
                dependsOnTaskID: newDependency.dependsOnTaskID
            )
        }

        // Build adjacency list: task -> [tasks it depends on]
        var adjacency: [UUID: [UUID]] = [:]
        for dep in existing {
            adjacency[dep.taskID, default: []].append(dep.dependsOnTaskID)
        }
        adjacency[newDependency.taskID, default: []].append(newDependency.dependsOnTaskID)

        // If `newDependency.taskID` is reachable from `newDependency.dependsOnTaskID`, adding creates a cycle.
        var visited: Set<UUID> = []
        var stack: [UUID] = [newDependency.dependsOnTaskID]

        while let current = stack.popLast() {
            if current == newDependency.taskID {
                throw DomainError.dependencyCycle(
                    from: newDependency.taskID,
                    to: newDependency.dependsOnTaskID
                )
            }
            if visited.insert(current).inserted {
                stack.append(contentsOf: adjacency[current, default: []])
            }
        }
    }
}

/// Validates the relationships between tasks, which no single task can check for itself.
/// Terminates even if the stored data already contains a cycle.
public enum TaskHierarchyValidator {
    /// Checks that `taskID` may be placed under `parentID`.
    public static func validateParent(
        _ parentID: UUID?,
        for taskID: UUID,
        in tasks: [TaskItem],
        dependencies: [TaskDependency] = []
    ) throws {
        guard let parentID else { return }
        if parentID == taskID { throw DomainError.selfParent(taskID: taskID) }

        var parents = parentMap(tasks)
        let newAncestors = ancestors(of: parentID, parents: parents).union([parentID])
        if newAncestors.contains(taskID) { throw DomainError.parentCycle(taskID: taskID, parentID: parentID) }

        parents[taskID] = parentID
        for dependency in dependencies { try validate(dependency, parents: parents) }
    }

    /// Checks that a dependency does not join a task to its own ancestor or descendant.
    public static func validate(_ dependency: TaskDependency, in tasks: [TaskItem]) throws {
        try validate(dependency, parents: parentMap(tasks))
    }

    /// Checks a complete set, for example after an import.
    public static func validateAll(tasks: [TaskItem], dependencies: [TaskDependency]) throws {
        let parents = parentMap(tasks)
        for task in tasks {
            if let parentID = task.parentTaskID, ancestors(of: task.id, parents: parents).contains(task.id) {
                throw DomainError.parentCycle(taskID: task.id, parentID: parentID)
            }
        }
        if areValid(dependencies, parents: parents) { return }
        // Something is wrong. Add them one at a time to report the first dependency that breaks a rule.
        var accepted: [TaskDependency] = []
        for dependency in dependencies {
            try DependencyValidator.validateAdding(dependency, to: accepted)
            try validate(dependency, parents: parents)
            accepted.append(dependency)
        }
    }

    /// Checks all dependencies in one pass, where adding them one at a time would search the graph for each.
    private static func areValid(_ dependencies: [TaskDependency], parents: [UUID: UUID]) -> Bool {
        var targets: [UUID: Set<UUID>] = [:]
        var waiting: [UUID: Int] = [:]
        for dependency in dependencies {
            guard (try? dependency.validate()) != nil, (try? validate(dependency, parents: parents)) != nil,
                  targets[dependency.taskID, default: []].insert(dependency.dependsOnTaskID).inserted else { return false }
            waiting[dependency.dependsOnTaskID, default: 0] += 1
        }
        // Remove tasks that nothing depends on until none is left. Only a cycle can remain.
        var free = targets.keys.filter { waiting[$0] == nil }
        var removed = 0
        while let task = free.popLast() {
            for target in targets[task] ?? [] {
                removed += 1
                waiting[target]! -= 1
                if waiting[target] == 0 { free.append(target) }
            }
        }
        return removed == dependencies.count
    }

    private static func validate(_ dependency: TaskDependency, parents: [UUID: UUID]) throws {
        let (task, target) = (dependency.taskID, dependency.dependsOnTaskID)
        if ancestors(of: task, parents: parents).contains(target)
            || ancestors(of: target, parents: parents).contains(task) {
            throw DomainError.dependencyWithinHierarchy(taskID: task, dependsOnTaskID: target)
        }
    }

    private static func parentMap(_ tasks: [TaskItem]) -> [UUID: UUID] {
        var parents: [UUID: UUID] = [:]
        for task in tasks { parents[task.id] = task.parentTaskID }
        return parents
    }

    /// Contains `taskID` itself only when it is part of a cycle.
    private static func ancestors(of taskID: UUID, parents: [UUID: UUID]) -> Set<UUID> {
        var found: Set<UUID> = []
        var current = parents[taskID]
        while let id = current, found.insert(id).inserted { current = parents[id] }
        return found
    }
}

/// Calculates project progress according to the project's configured `ProjectProgressMethod`.
/// Archived tasks still count, so archiving a task never changes progress.
public enum ProjectProgressCalculator {
    /// Returns a value in `0.0...1.0`.
    public static func progress(
        for project: Project,
        tasks: [TaskItem],
        milestones: [Milestone]
    ) -> Double {
        let projectTasks = tasks.filter { $0.projectID == project.id && $0.deletedAt == nil }

        switch project.progressMethod {
        case .manual:
            return min(max(project.manualProgress ?? 0.0, 0.0), 1.0)

        case .taskCount:
            return completedShare(of: projectTasks) { _ in 1 }

        case .priorityWeighted:
            return completedShare(of: projectTasks, weight: \.priority.weight)

        case .durationWeighted:
            // A task without an estimate counts as an average one, so it cannot be overlooked.
            let estimates = projectTasks.compactMap(\.estimatedDuration)
            let average = estimates.isEmpty ? 1 : estimates.reduce(0, +) / Double(estimates.count)
            return completedShare(of: projectTasks) { $0.estimatedDuration ?? average }

        case .milestoneBased:
            let projectMilestones = milestones.filter { $0.projectID == project.id && $0.deletedAt == nil }
            guard !projectMilestones.isEmpty else { return 0.0 }
            return Double(projectMilestones.filter(\.isCompleted).count) / Double(projectMilestones.count)
        }
    }

    private static func completedShare(of tasks: [TaskItem], weight: (TaskItem) -> Double) -> Double {
        let total = tasks.reduce(0) { $0 + weight($1) }
        guard total > 0 else { return 0 }
        return tasks.filter(\.isCompleted).reduce(0) { $0 + weight($1) } / total
    }
}
