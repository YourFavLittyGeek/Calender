import Foundation
import Application
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Understanding a sentence, on the iPhone
//
// Fixed rules read everyday sentences first (AssistantReader in
// Packages/Core); they need no model and work on every iPhone. Only what
// they are not sure about goes to Apple's on-device model. It talks with the
// user, sees the last messages and today, and has tools to look things up and
// to propose changes (AskTools.swift). If it cannot, it only sorts the words of
// the sentence into named fields, and whatever the user never said is taken
// out again. Which task and which day are meant is worked out by
// AssistantPlanner (Packages/Core), and nothing is saved before the user
// approves it. There is no server and no other model.

/// Whether the model can be used, and if not, what the user can do.
enum AskAvailability: Equatable {
    case ready
    case needsNewerSystem
    case unsupportedPhone
    case switchedOff
    case downloading
    case unavailable

    var title: String {
        switch self {
        case .ready: ""
        case .needsNewerSystem: "Ask needs a newer iOS"
        case .unsupportedPhone: "This iPhone cannot run Ask"
        case .switchedOff: "Turn on Apple Intelligence"
        case .downloading: "Almost ready"
        case .unavailable: "Ask is not available now"
        }
    }

    var text: String {
        switch self {
        case .ready: ""
        case .needsNewerSystem:
            "Ask uses Apple Intelligence on your iPhone, from iOS 26. If your iPhone is up to date, install the app again with Xcode 26 or newer."
        case .unsupportedPhone:
            "It needs an iPhone 15 Pro or newer. Everything else in the app works without it."
        case .switchedOff:
            "Open the Settings app, then Apple Intelligence & Siri, and turn on Apple Intelligence. Then come back here."
        case .downloading:
            "Your iPhone is still downloading Apple Intelligence. Keep it on Wi-Fi and power, and try again later."
        case .unavailable:
            "Apple Intelligence cannot be used right now. Please try again later."
        }
    }
}

struct AskProblem: Error {
    let text: String
}

enum AskReader {
    static var availability: AskAvailability {
        #if DEBUG
        if isScripted { return .ready }
        #endif
        #if canImport(FoundationModels)
        if #available(iOS 26, *) {
            return switch SystemLanguageModel.default.availability {
            case .available: .ready
            case .unavailable(.deviceNotEligible): .unsupportedPhone
            case .unavailable(.appleIntelligenceNotEnabled): .switchedOff
            case .unavailable(.modelNotReady): .downloading
            case .unavailable: .unavailable
            }
        }
        #endif
        return .needsNewerSystem
    }

    /// What the fixed rules are sure about. Nil leaves it to the model.
    static func known(_ text: String, with rules: AssistantReader, at now: Moment) -> [AssistantRequest]? {
        #if DEBUG
        if isScripted { return nil }
        #endif
        return rules.read(text, at: now)
    }

    /// Nil if there is no model, or it could not answer.
    /// - Returns: What the model says. What it would change is in `tools`.
    static func talk(_ text: String, earlier: [AskSession.Message], _ tools: AskTools) async -> String? {
        #if DEBUG
        if isScripted { return nil }
        #endif
        #if canImport(FoundationModels)
        if #available(iOS 26, *), availability == .ready {
            return await AppleModel.talk(tools.prompt(text, earlier: earlier), tools)
        }
        #endif
        return nil
    }

    static func read(_ text: String, with rules: AssistantReader, at now: Moment) async throws -> [AssistantRequest] {
        #if DEBUG
        if isScripted { return AssistantRequest.question(in: text).map { [$0] } ?? scripted(text) }
        #endif
        if let requests = rules.read(text, at: now) { return requests }
        #if canImport(FoundationModels)
        if #available(iOS 26, *), availability == .ready {
            return rules.checked(try await AppleModel.read(text), against: text, at: now)
        }
        #endif
        throw AskProblem(text: "I did not understand that. Try a short sentence, such as “Add an event lunch with Mia on Friday from 1 to 2pm” or “Move the dentist to Monday”. Say “help” to see what I can do.")
    }

    #if DEBUG
    // The computers that run the UI tests have no Apple Intelligence. With
    // this argument a fixed rule stands in for the model there, so that the
    // cards, saving and Undo can be tested. It is not in a Release build.
    private static let isScripted = ProcessInfo.processInfo.arguments.contains("-uiTestingAsk")

    /// One request for each sentence: "finish X", or "add X | when".
    private static func scripted(_ text: String) -> [AssistantRequest] {
        text.split(separator: ".").map { sentence in
            let sentence = sentence.trimmingCharacters(in: .whitespaces)
            let parts = sentence.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            let words = (parts.first ?? "").split(separator: " ", maxSplits: 1).map(String.init)
            guard words.count == 2, let kind = AssistantRequest.Kind(rawValue: words[0].lowercased()) else {
                return AssistantRequest(.other, sentence)
            }
            return AssistantRequest(
                kind, words[1], when: parts.count > 1 ? parts[1] : nil,
                minutesBefore: parts.count > 2 ? Int(parts[2]) : nil
            )
        }
    }
    #endif
}

#if canImport(FoundationModels)
@available(iOS 26, *)
@Generable
private struct Understood {
    @Guide(description: "One entry for each thing the person asks for, in the same order", .maximumCount(10))
    var requests: [UnderstoodItem]
}

@available(iOS 26, *)
@Generable
private struct UnderstoodItem {
    @Guide(description: "add: a new task or to-do. event: a new meeting, appointment, class or anything else that happens at a time. move: another day or time for something that exists. finish: an existing task is done. delete: remove or cancel something that exists. remind: only a reminder. show: a question about what is on a day or in a week. find: a question about when one named thing is. free: a question about free time. overdue: a question about what is overdue. plan: find times for all tasks of a day or week. summary: sum up a day, week or month. done: a question about what was finished. conflicts: a question about what overlaps. next: what to do or start now. about: how one project or area is going. other: small talk and anything else")
    var kind: UnderstoodKind
    @Guide(description: "Short title in the person's own words, without its date, time or reminder. For about, the name of the project or area. Empty for show, free, overdue, plan, summary, done, conflicts and next")
    var task: String
    @Guide(description: "The day and start time copied from the sentence, such as 'tomorrow at 3pm', 'by Friday', 'this week' or 'every Monday at 6pm'. Leave out if the person said no day and no time")
    var when: String?
    @Guide(description: "When it ends, copied from the sentence, such as '5pm'. Leave out if none was said")
    var end: String?
    @Guide(description: "How many minutes it takes. Leave out if no length was said")
    var lengthMinutes: Int?
    @Guide(description: "The project or area the person named for a new task. Leave out if none was said")
    var place: String?
    @Guide(description: "For a reminder before the task: how many minutes before. One hour is 60, one day is 1440. Leave out if none was said")
    var reminderMinutesBefore: Int?
    @Guide(description: "For a reminder at a time of its own: that time in the person's own words. Leave out if none was said")
    var reminderTime: String?
}

@available(iOS 26, *)
@Generable
private enum UnderstoodKind {
    case add, event, move, finish, delete, remind, show, find, free, overdue, plan, summary, done, conflicts, next, about, other
}

@available(iOS 26, *)
@Generable
private enum LookUpKind {
    case schedule, find, free, overdue, finished, conflicts, project, next, summary
}

@available(iOS 26, *)
private struct LookUpTool: Tool {
    let name = "lookUp"
    let description = "Reads the person's tasks and calendar"
    let tools: AskTools

    @Generable
    struct Arguments {
        @Guide(description: "schedule: what is on some days. find: tasks and events by words. free: free time. overdue. finished: what was done. conflicts: what overlaps. project: how a project or area is going. next: what to do now. summary: a period summed up")
        var what: LookUpKind
        @Guide(description: "For find: the words. For project: its name")
        var words: String?
        @Guide(description: "The days, such as 'tomorrow', 'Friday' or 'this week'")
        var when: String?
        @Guide(description: "For free: the shortest length that is useful")
        var minutes: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let what: AskTools.LookUp = switch arguments.what {
        case .schedule: .schedule
        case .find: .find
        case .free: .free
        case .overdue: .overdue
        case .finished: .finished
        case .conflicts: .conflicts
        case .project: .project
        case .next: .next
        case .summary: .summary
        }
        return await tools.lookUp(what, arguments.words, when: arguments.when, minutes: arguments.minutes)
    }
}

@available(iOS 26, *)
@Generable
private enum ChangeKind {
    case add, event, move, finish, delete, remind
}

@available(iOS 26, *)
private struct ChangeTool: Tool {
    let name = "proposeChange"
    let description = "Shows the person a card with one change, which they approve or not. Call it once for each change"
    let tools: AskTools

    @Generable
    struct Arguments {
        @Guide(description: "add: a new task. event: a new event at a time. move: another day or time. finish: a task is done. delete. remind: a reminder for a task")
        var kind: ChangeKind
        @Guide(description: "The title. For something that exists, its exact title")
        var title: String
        @Guide(description: "Day and start time, copied from the person or from what you looked up, such as 'tomorrow at 3pm'")
        var when: String?
        @Guide(description: "When it ends, such as '5pm'")
        var end: String?
        @Guide(description: "How many minutes it takes, if that was said")
        var minutes: Int?
        @Guide(description: "The area or project, if one was named")
        var place: String?
        @Guide(description: "A reminder this many minutes before, if one was asked for")
        var reminderMinutesBefore: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let kind: AssistantRequest.Kind = switch arguments.kind {
        case .add: .add
        case .event: .event
        case .move: .move
        case .finish: .finish
        case .delete: .delete
        case .remind: .remind
        }
        let isReminder = kind == .remind && arguments.reminderMinutesBefore == nil
        return await tools.propose(AssistantRequest(
            kind, arguments.title, when: isReminder ? nil : arguments.when, place: arguments.place,
            minutesBefore: arguments.reminderMinutesBefore, remindAt: isReminder ? arguments.when : nil,
            until: arguments.end, minutes: arguments.minutes
        ))
    }
}

@available(iOS 26, *)
private enum AppleModel {
    private static let talkInstructions = """
        You are the assistant in a planner app. Help the person with their tasks and calendar, in one to three short, \
        friendly sentences without lists. \
        Use lookUp before you say anything about their plans that is not in the message. Never make up a task, an event or a time. \
        To change something, use proposeChange. It only shows a card; the person approves it. Say what you suggest, never that it is done. \
        If something important is missing, such as the day of an event, ask one short question. \
        "It" and "that" mean what was talked about last. \
        If they are stressed or unsure, look up what is overdue or next and suggest one first step. \
        For a big goal, propose two to four small tasks for it. \
        If the request has nothing to do with planning, answer briefly and offer help with their day.
        """

    /// A new session each time: what is remembered is in the prompt, and tasks may have changed since.
    /// Nil if it could not answer, and then the sentence is read without talking.
    static func talk(_ prompt: String, _ tools: AskTools) async -> String? {
        let session = LanguageModelSession(
            tools: [LookUpTool(tools: tools), ChangeTool(tools: tools)], instructions: talkInstructions
        )
        guard let answer = try? await session.respond(to: prompt, options: GenerationOptions(temperature: 0.3)) else { return nil }
        return await tools.checkedAnswer(answer.content)
    }

    private static let instructions = """
        You turn what a person says to their planner into a list of requests. \
        Copy days and times exactly as the person said them. Never work out a date, and never add a day, a time, \
        a reminder or a task that the person did not mention. If no day and no time was said, leave them out. \
        "I should really start on my thesis" is one request: add, task "Start on thesis", and nothing else. \
        "Put gym in my calendar on Friday from 5 to 6" is one request: event, task "Gym", when "Friday at 5", end "6". \
        "I am not going to the dentist any more" is one request: delete, task "Dentist". \
        Example: "Call Mia tomorrow at 3 and remind me 10 minutes before. Move Cardio to Friday" is two requests: \
        add, task "Call Mia", when "tomorrow at 3", reminderMinutesBefore 10; and move, task "Cardio", when "Friday". \
        "Plan the reading for Friday" is one request: add, task "Reading", when "Friday". \
        "Am I busy on Friday?" is one request: show, when "Friday". \
        "I want to go running each Monday at 7" is one request: add, task "Go running", when "every Monday at 7". \
        "Did I get much done last week?" is one request: done, when "last week". \
        "I have no idea where to begin" is one request: next.
        """

    /// A new session each time, so an earlier message never leaks into this one.
    static func read(_ text: String) async throws -> [AssistantRequest] {
        do {
            let session = LanguageModelSession(instructions: instructions)
            let answer = try await session.respond(
                to: text, generating: Understood.self, options: GenerationOptions(sampling: .greedy)
            )
            return answer.content.requests.map { item in
                AssistantRequest(
                    kind(item.kind), item.task, when: item.when, place: item.place,
                    minutesBefore: item.reminderMinutesBefore, remindAt: item.reminderTime,
                    until: item.end, minutes: item.lengthMinutes
                )
            }
        } catch let error as LanguageModelSession.GenerationError {
            throw AskProblem(text: Self.text(for: error))
        }
    }

    private static func kind(_ kind: UnderstoodKind) -> AssistantRequest.Kind {
        switch kind {
        case .add: .add
        case .event: .event
        case .delete: .delete
        case .find: .find
        case .free: .free
        case .move: .move
        case .finish: .finish
        case .remind: .remind
        case .show: .show
        case .overdue: .overdue
        case .plan: .plan
        case .summary: .summary
        case .done: .done
        case .conflicts: .conflicts
        case .next: .next
        case .about: .about
        case .other: .other
        }
    }

    private static func text(for error: LanguageModelSession.GenerationError) -> String {
        switch error {
        case .unsupportedLanguageOrLocale: "Apple Intelligence does not support this language yet. Please try English."
        case .exceededContextWindowSize: "That is too long. Please ask for a few things at a time."
        case .guardrailViolation, .refusal: "Apple Intelligence would not answer that. Try other words, or use the + button."
        case .assetsUnavailable: AskAvailability.downloading.text
        case .rateLimited: "Your iPhone is busy. Please try again in a moment."
        default: "I did not understand that. Please say it another way."
        }
    }
}
#endif
