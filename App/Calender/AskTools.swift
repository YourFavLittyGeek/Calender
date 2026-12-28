import Foundation
import Domain
import Application

// MARK: - What Apple's model can do in Ask
//
// For what the fixed rules are not sure about, the on-device model answers
// in its own words. It gets the last few messages and a short picture of
// today, and has two tools: look something up, and propose a change. Both go
// through the same rules as everything else in Ask. So dates are worked out
// by AssistantPlanner and not by the model, a day or time that neither the
// user nor the calendar named is sent back to it, and a change is only ever a
// card that waits for ✓. Nothing here leaves the iPhone.

@MainActor
final class AskTools {
    enum LookUp: String, CaseIterable, Sendable {
        case schedule, find, free, overdue, finished, conflicts, project, next, summary
    }

    private let model: AppModel
    private let reader: AssistantReader
    private let now: Moment
    /// Everything that was said or looked up: what a change may be made of.
    private var known: String
    private(set) var proposals: [AssistantProposal] = []
    private(set) var isChoice = false
    /// What the last look showed, to stand below the answer as it really is.
    private(set) var sections: [AskAnswer.Section] = []
    private(set) var needsWorkingHours = false
    private var lastProblem: String?

    init(_ model: AppModel, _ text: String, earlier: [AskSession.Message]) {
        self.model = model
        reader = model.assistantReader
        now = model.assistantNow
        known = (earlier.suffix(Self.remembered).flatMap { [$0.question] + $0.cards.map { "\($0.title) \($0.detail)" } } + [text]).joined(separator: "\n")
    }

    // The model of iOS 26 holds about 4000 tokens, with the tools and its answer.
    private static let remembered = 4, longestMessage = 300, longestLook = 1400, mostCards = 6

    /// What the model reads: today, what was said before, and the message.
    func prompt(_ text: String, earlier: [AskSession.Message]) -> String {
        var parts = ["Now it is \(now.date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute()))."]
        let places = model.categories.map(\.name) + model.projects.map(\.title)
        if !places.isEmpty { parts.append("Areas and projects: \(places.prefix(20).joined(separator: ", ")).") }
        let today = render(model.assistantAnswer(.show(model.todayDay...model.todayDay)), limit: 600)
        parts.append("Today:\n\(today)")
        known += "\n" + today
        let before = earlier.suffix(Self.remembered).map { message in
            let cards = message.cards.map { "[Card: \($0.title), \($0.detail), \(Self.word($0.state))]" }
            return "Person: \(message.question.prefix(Self.longestMessage))\nYou: "
                + ([String((message.answer ?? "").prefix(Self.longestMessage))] + cards.prefix(4)).joined(separator: " ")
        }
        if !before.isEmpty { parts.append("Earlier:\n" + before.joined(separator: "\n")) }
        parts.append("Person: \(text)")
        return parts.joined(separator: "\n\n")
    }

    private static func word(_ state: AskSession.Card.State) -> String {
        switch state {
        case .waiting, .saving: "waiting for approval"
        case .saved: "saved"
        case .dismissed, .undone: "not done"
        case .failed: "could not be saved"
        }
    }

    func lookUp(_ what: LookUp, _ words: String?, when: String?, minutes: Int?) -> String {
        let kind: AssistantRequest.Kind = switch what {
        case .schedule: .show
        case .find: .find
        case .free: .free
        case .overdue: .overdue
        case .finished: .done
        case .conflicts: .conflicts
        case .project: .about
        case .next: .next
        case .summary: .summary
        }
        let result = model.assistantPlan([AssistantRequest(kind, words ?? "", when: when, minutes: minutes)])
        guard !result.questions.isEmpty else {
            return result.notes.isEmpty ? "Nothing found. Name a day, such as tomorrow or this week." : result.notes.joined(separator: " ")
        }
        let answers = result.questions.map(model.assistantAnswer)
        sections = answers.flatMap(\.sections)
        needsWorkingHours = answers.contains(where: \.needsWorkingHours)
        let text = answers.map { render($0, limit: Self.longestLook) }.joined(separator: "\n")
        known += "\n" + text
        return text
    }

    /// Makes a card, or says why not, so that the model can ask or try again.
    func propose(_ request: AssistantRequest) -> String {
        guard proposals.count < Self.mostCards else { return "That is enough for now. Ask the person to go through these first." }
        // A new task may be the model's idea, such as a step towards a goal. Its day may not.
        let said = request.kind == .add ? known + "\n" + request.task : known
        guard var checked = reader.checked([request], against: said, at: now).first, checked.kind == request.kind else {
            return problem("The person did not ask for that. Ask what they want.")
        }
        if let when = request.when, checked.when != when {
            guard checked.when != nil else {
                return problem("Nobody said “\(when)”. Copy the day and time from the person or from what you looked up, or leave it out.")
            }
        }
        // The rules may only add a day to a message that has one; here they read a whole conversation.
        if request.when == nil { (checked.when, checked.until) = (nil, request.until == nil ? nil : checked.until) }
        if request.minutes == nil { checked.minutes = nil }
        let result = model.assistantPlan([checked])
        guard !result.proposals.isEmpty else {
            return problem(result.notes.isEmpty ? "That is not clear enough. Ask one short question." : result.notes.joined(separator: " "))
        }
        let new = result.proposals.filter { !proposals.contains($0) }
        proposals += new
        lastProblem = nil
        if result.isChoice {
            isChoice = true
            return "Several fit, and a card for each is shown. Ask the person which one."
        }
        let cards = model.assistantCards(result.proposals).map { "\($0.title), \($0.detail)" + ($0.warning.map { ". \($0)" } ?? "") }
        return "Shown as a card that waits for approval: " + cards.joined(separator: "; ") + (result.notes.isEmpty ? "" : ". " + result.notes.joined(separator: " "))
    }

    private func problem(_ text: String) -> String {
        lastProblem = text
        return text
    }

    /// The model's words, unless they say that something was done: only ✓ does that.
    func checkedAnswer(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let claims = #"\b(?:i|i['’]ve|i have|has been|have been|is now|are now)\s+(?:just |now |also |already )?(?:added|moved|deleted|removed|scheduled|created|booked|cancell?ed|completed|marked|rescheduled|set|finished|updated|saved)\b"#
        if !text.isEmpty, text.range(of: claims, options: [.regularExpression, .caseInsensitive]) == nil { return text }
        switch proposals.count {
        case 0: return lastProblem == nil && !text.isEmpty && !sections.isEmpty ? "Here is what I found:" : "Nothing was changed. Tell me what to change, and which day."
        case 1: return "Here is what I would do:"
        default: return isChoice ? "Which one do you mean?" : "Here is what I would change:"
        }
    }

    private func render(_ answer: AskAnswer, limit: Int) -> String {
        var lines = [answer.text]
        for section in answer.sections {
            if let title = section.title { lines.append("\(title):") }
            lines += section.lines.map { line in
                "- \(line.title)" + (line.detail.map { ", \($0)" } ?? "") + (line.isDone ? ", done" : "")
            }
            if section.more > 0 { lines.append("- and \(section.more) more") }
        }
        var text = ""
        for line in lines {
            guard text.count + line.count < limit else { return text + "\n- and more" }
            text += (text.isEmpty ? "" : "\n") + line
        }
        return text
    }
}
