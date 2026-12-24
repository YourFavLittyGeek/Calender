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

/// Calculates project progress according to the project's configured `ProjectProgressMethod`.
public enum ProjectProgressCalculator {
    /// Returns a value in `0.0...1.0`.
    public static func progress(
        for project: Project,
        tasks: [TaskItem],
        milestones: [Milestone]
    ) -> Double {
        let projectTasks = tasks.filter { $0.projectID == project.id && $0.deletedAt == nil }
        let projectMilestones = milestones.filter { $0.projectID == project.id && $0.deletedAt == nil }

        switch project.progressMethod {
        case .manual:
            return min(max(project.manualProgress ?? 0.0, 0.0), 1.0)

        case .taskCount:
            guard !projectTasks.isEmpty else { return 0.0 }
            let completed = projectTasks.filter { $0.status == .completed || $0.status == .archived }.count
            return Double(completed) / Double(projectTasks.count)

        case .priorityWeighted:
            let totalWeight = projectTasks.reduce(0.0) { $0 + $1.priority.weight }
            guard totalWeight > 0 else { return 0.0 }
            let completedWeight = projectTasks
                .filter { $0.status == .completed || $0.status == .archived }
                .reduce(0.0) { $0 + $1.priority.weight }
            return completedWeight / totalWeight

        case .durationWeighted:
            let totalDuration = projectTasks.reduce(0.0) { $0 + ($1.estimatedDuration ?? 0.0) }
            guard totalDuration > 0 else {
                // Fall back to equal task count if no task carries a duration estimate.
                guard !projectTasks.isEmpty else { return 0.0 }
                let completed = projectTasks.filter { $0.status == .completed || $0.status == .archived }.count
                return Double(completed) / Double(projectTasks.count)
            }
            let completedDuration = projectTasks
                .filter { $0.status == .completed || $0.status == .archived }
                .reduce(0.0) { $0 + ($1.estimatedDuration ?? 0.0) }
            return completedDuration / totalDuration

        case .milestoneBased:
            guard !projectMilestones.isEmpty else { return 0.0 }
            let completed = projectMilestones.filter(\.isCompleted).count
            return Double(completed) / Double(projectMilestones.count)
        }
    }
}
