import Foundation
import Application
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Understanding a sentence, on the iPhone
//
// Apple's on-device model reads what was typed and returns the user's
// own words in named fields. It gets that sentence and nothing else: no
// tasks, no dates, no IDs. Which task and which day are meant is worked
// out by AssistantPlanner (Packages/Core), and nothing is saved before
// the user approves it. There is no server and no other model.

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

    static func read(_ text: String) async throws -> [AssistantRequest] {
        // Plain questions are understood without the model.
        if let question = AssistantRequest.question(in: text) { return [question] }
        #if DEBUG
        if isScripted { return scripted(text) }
        #endif
        #if canImport(FoundationModels)
        if #available(iOS 26, *) { return try await AppleModel.read(text) }
        #endif
        throw AskProblem(text: AskAvailability.needsNewerSystem.text)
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
    @Guide(description: "add: a new task. move: another day or time for an existing task. finish: an existing task is done. remind: only a reminder. show: a question about what is on a day or in a week. overdue: a question about what is overdue. plan: find times for all tasks of a day or week. other: anything else")
    var kind: UnderstoodKind
    @Guide(description: "Short title of the task, without its date, time or reminder. Empty for show, overdue and plan")
    var task: String
    @Guide(description: "The day and time in the person's own words, such as 'tomorrow at 3pm', 'by Friday' or 'this week'. Leave out if none was said")
    var when: String?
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
    case add, move, finish, remind, show, overdue, plan, other
}

@available(iOS 26, *)
private enum AppleModel {
    private static let instructions = """
        You turn what a person says to their planner into a list of requests. \
        Copy days and times exactly as the person said them. Never work out a date, and never add a day, a time, \
        a reminder or a task that the person did not mention. \
        Example: "Call Mia tomorrow at 3 and remind me 10 minutes before. Move Cardio to Friday" is two requests: \
        add, task "Call Mia", when "tomorrow at 3", reminderMinutesBefore 10; and move, task "Cardio", when "Friday". \
        "Plan the reading for Friday" is one request: add, task "Reading", when "Friday". \
        "Am I busy on Friday?" is one request: show, when "Friday".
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
                    minutesBefore: item.reminderMinutesBefore, remindAt: item.reminderTime
                )
            }
        } catch let error as LanguageModelSession.GenerationError {
            throw AskProblem(text: Self.text(for: error))
        }
    }

    private static func kind(_ kind: UnderstoodKind) -> AssistantRequest.Kind {
        switch kind {
        case .add: .add
        case .move: .move
        case .finish: .finish
        case .remind: .remind
        case .show: .show
        case .overdue: .overdue
        case .plan: .plan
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
