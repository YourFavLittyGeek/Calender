import SwiftUI
import Domain
import Application

/// The conversation. Kept while the app runs, never stored.
@MainActor @Observable
final class AskSession {
    struct Card: Identifiable {
        enum State: Equatable {
            case waiting, saving, dismissed
            /// With the history entry that undoes it.
            case saved(UUID)
            case undone
            case failed(String)
        }

        let id = UUID()
        var proposal: AssistantProposal
        /// What it came from, for a correction such as "make it 4pm".
        var request: AssistantRequest?
        /// What the card says, as it was when it was proposed.
        var title: String
        var detail: String
        let symbol: String
        var warning: String?
        /// Free times near it, if something is in its way.
        var times: [Date] = []
        let isReminder: Bool
        var state = State.waiting
    }

    struct Message: Identifiable {
        let id = UUID()
        let question: String
        /// Nil while the model is reading.
        var answer: String?
        var sections: [AskAnswer.Section] = []
        var cards: [Card] = []
        var needsWorkingHours = false
        /// Only one of the cards is meant.
        var isChoice = false
        /// What was asked back about, such as an event without a day.
        var pending: AssistantRequest?
        /// For "and tomorrow?".
        var request: AssistantRequest?
    }

    var draft = ""
    private(set) var messages: [Message] = []
    private(set) var isReading = false

    /// - Parameter question: One to ask again. Nil sends what was typed.
    func send(_ model: AppModel, again question: String? = nil) async {
        let text = question ?? draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isReading else { return }
        if question == nil { draft = "" }
        isReading = true
        defer { isReading = false }
        let message = Message(question: text)
        messages.append(message)
        if let reply = AssistantReply(text), let answer = await answer(to: reply, model) {
            update(message.id) { $0.answer = answer }
            return
        }
        do {
            let now = model.assistantNow
            let last = lastCard, reader = model.assistantReader
            let pending = messages.dropLast().last?.pending
            let reply = reader.followUp(text, pending: pending, last: last.flatMap { Self.last($0.card, model) }, at: now)
                ?? foundFollowUp(text, reader, now)
            var requests: [AssistantRequest]
            if let reply {
                requests = [reply]
            } else if let again = reader.again(text, after: messages.dropLast().last?.request, at: now) {
                requests = [again]
            } else if let known = AskReader.known(text, with: reader, at: now) {
                requests = known
            } else {
                let earlier = Array(messages.dropLast()), tools = AskTools(model, text, earlier: earlier)
                if let said = await AskReader.talk(text, earlier: earlier, tools) {
                    show(said, from: tools, in: message.id, model)
                    return
                }
                requests = try await AskReader.read(text, with: reader, at: now)
            }
            // "Mark it as done": what was talked about last.
            if let name = last?.card.title ?? foundTitle {
                for index in requests.indices where ["it", "that", "this", "that one", "this one"].contains(requests[index].task.lowercased()) {
                    requests[index].task = name
                }
            }
            let result = model.assistantPlan(requests)
            // The corrected card takes the place of the old one.
            if let reply, reply.kind == .delete || !result.proposals.isEmpty, let last, last.card.state == .waiting, pending == nil {
                set(.dismissed, last.card.id, last.message)
                if reply.kind == .delete {
                    update(message.id) { $0.answer = "Left out “\(last.card.title)”." }
                    return
                }
            }
            let answers = result.questions.map(model.assistantAnswer)
            var lines = result.notes
            if !result.proposals.isEmpty {
                lines.insert(result.isChoice ? "Which one do you mean?" : result.proposals.count == 1 ? "Here is what I would do:" : "Here is what I would change:", at: 0)
            } else if result.hasOther || (lines.isEmpty && answers.isEmpty) {
                lines.append("I can add, move and delete tasks and events, finish tasks and set reminders. I can also show a day or a week, find something, look for free time, say what is overdue and plan your week.")
            }
            update(message.id) {
                $0.answer = (answers.map(\.text) + lines).joined(separator: "\n\n")
                $0.needsWorkingHours = answers.contains(where: \.needsWorkingHours)
                $0.sections = answers.flatMap(\.sections)
                $0.pending = result.pending
                $0.isChoice = result.isChoice
                $0.cards = model.assistantCards(result.proposals + answers.flatMap(\.proposals))
                $0.request = requests.last
                if $0.cards.count == 1, requests.count == 1 {
                    $0.cards[0].request = requests[0]
                    // A free time that was found can be corrected like anything else that is new.
                    if requests[0].kind == .slot {
                        let isNew = if case .add = $0.cards[0].proposal.change { true } else { false }
                        $0.cards[0].request = AssistantRequest(isNew ? .add : .move, requests[0].task, minutes: requests[0].minutes)
                    }
                }
            }
        } catch {
            // The words come back, so they need not be typed again.
            if draft.isEmpty { draft = text }
            let problem = (error as? AskProblem)?.text ?? "I did not understand that. Please say it another way."
            update(message.id) { $0.answer = problem }
        }
    }

    /// An answer in the model's words, with the cards it proposed, or else what it looked at.
    private func show(_ text: String, from tools: AskTools, in message: UUID, _ model: AppModel) {
        update(message) {
            $0.answer = text
            $0.cards = model.assistantCards(tools.proposals)
            $0.isChoice = tools.isChoice
            $0.sections = $0.cards.isEmpty ? tools.sections : []
            $0.needsWorkingHours = $0.cards.isEmpty && tools.needsWorkingHours
        }
    }

    /// The card of the last answer, if it had exactly one.
    private var lastCard: (card: Card, message: UUID)? {
        guard let message = messages.dropLast().suffix(3).last(where: { !$0.cards.isEmpty }), message.cards.count == 1, let card = message.cards.first,
              card.state != .dismissed, card.state != .undone else { return nil }
        return (card, message.id)
    }

    /// The only thing that the last answer showed.
    private var foundTitle: String? {
        guard let message = messages.dropLast().last, message.cards.isEmpty else { return nil }
        let lines = message.sections.flatMap(\.lines)
        return lines.count == 1 && message.request?.kind == .find ? lines[0].title : nil
    }

    /// "When is the dentist?" and then "move it to Friday".
    private func foundFollowUp(_ text: String, _ reader: AssistantReader, _ now: Moment) -> AssistantRequest? {
        guard let foundTitle, text.range(of: #"\b(it|that|this)\b"#, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        let last = AssistantReader.Last(request: AssistantRequest(.find, foundTitle), when: nil, minutes: nil, isWaiting: false)
        return reader.followUp(text, pending: nil, last: last, at: now)
    }

    /// Nil if the words mean something else here.
    private func answer(to reply: AssistantReply, _ model: AppModel) async -> String? {
        let before = messages.dropLast()
        let open = before.suffix(3).last { message in message.cards.contains { $0.state == .waiting } }
        let waiting = open?.cards.filter { $0.state == .waiting } ?? []
        func save(_ card: Card, in message: UUID) async -> String {
            await approve(card, in: message, model)
            await model.refresh()
            if case .failed(let problem) = state(card.id, message) { return "I could not save “\(card.title)”. \(problem)" }
            return "Done: “\(card.title)”. Say “undo” to take it back."
        }
        switch reply {
        case .hello:
            return "Hello! Ask me what is next, or tell me what to add."
        case .thanks:
            return "You are welcome."
        case .help:
            return """
                I can change your plans, and you approve each change:
                • “Add an event lunch with Mia on Friday from 1 to 2pm, remind me 30 minutes before”
                • “Add gym every Monday at 6pm”
                • “Push the dentist by an hour”, “Rename Report to Final report”, “Make it urgent”
                • “Move all overdue tasks to tomorrow”

                I can answer:
                • “What should I do now?”, “Summarize my week”
                • “Am I free tomorrow at 3?”, “Find time for a 1 hour workout this week”
                • “Do I have any conflicts?”, “Which day is the busiest?”, “Find dentist”

                You can also just say “yes”, “no” or “undo”.
                """
        case .yes:
            guard before.last?.pending == nil else { return nil }
            guard let open, !waiting.isEmpty else { return "There is nothing to approve." }
            if open.isChoice, waiting.count > 1 { return "Which one? Say “the first one” or “the second one”." }
            if waiting.count == 1 { return await save(waiting[0], in: open.id) }
            await approveAll(in: open.id, model)
            await model.refresh()
            let failed = waiting.count { isFailed($0.id, open.id) }
            return failed == 0 ? "Done, all \(waiting.count) are saved." : "\(waiting.count - failed) are saved. \(failed) could not be, see above."
        case .no:
            guard let open, !waiting.isEmpty else { return "All right." }
            for card in waiting { set(.dismissed, card.id, open.id) }
            return waiting.count == 1 ? "Left out “\(waiting[0].title)”." : "Left out all \(waiting.count)."
        case .choose(let index):
            guard before.last?.pending == nil, let open, open.id == before.last?.id, waiting.count > 1 else { return nil }
            guard let card = index == .max ? waiting.last : waiting.dropFirst(index).first else { return "There are only \(waiting.count)." }
            return await save(card, in: open.id)
        case .undo:
            for message in before.reversed() {
                guard let card = message.cards.last(where: { if case .saved = $0.state { true } else { false } }) else { continue }
                await undo(card, in: message.id, model)
                await model.refresh()
                return state(card.id, message.id) == .undone ? "Undone: “\(card.title)”." : "I could not undo “\(card.title)”, because it was changed since."
            }
            return "There is nothing here to undo."
        }
    }

    private static func last(_ card: Card, _ model: AppModel) -> AssistantReader.Last? {
        guard var request = card.request else { return nil }
        request.task = card.title
        var when: TypedEntry.When?
        var minutes: Int?
        switch card.proposal.change {
        case .add(let found, _, _, _): (when, minutes) = (found, card.proposal.minutes)
        case .move(_, let found): when = found
        case .event(let interval, let isAllDay, _), .moveEvent(_, let interval, let isAllDay):
            let start = LocalDateTime(interval.start, in: .current)
            when = isAllDay ? .init(.plannedDay, start.day) : .init(.scheduled, start.day, .init(hour: start.hour, minute: start.minute))
            minutes = isAllDay ? nil : Int(interval.duration / 60)
        default: break
        }
        return .init(request: request, when: when, minutes: minutes, isWaiting: card.state == .waiting)
    }

    func useUsualHours(for message: Message, _ model: AppModel) async {
        update(message.id) { $0.needsWorkingHours = false }
        await model.useDefaultWorkingHours()
        await model.refresh()
        await send(model, again: message.question)
    }

    func approve(_ card: Card, in message: UUID, _ model: AppModel) async {
        guard state(card.id, message) == .waiting || isFailed(card.id, message) else { return }
        set(.saving, card.id, message)
        switch await model.carryOut(card.proposal) {
        case .success(let entry):
            set(.saved(entry), card.id, message)
            update(message) { message in
                guard message.isChoice else { return }
                for index in message.cards.indices where message.cards[index].state == .waiting { message.cards[index].state = .dismissed }
            }
        case .failure(let problem): set(.failed(problem.text), card.id, message)
        }
    }

    /// One after the other, because one may build on another.
    func approveAll(in message: UUID, _ model: AppModel) async {
        for card in messages.first(where: { $0.id == message })?.cards ?? [] where card.state == .waiting {
            await approve(card, in: message, model)
        }
    }

    func dismiss(_ card: Card, in message: UUID, _ model: AppModel) {
        set(.dismissed, card.id, message)
        checkAgain(message, model)
    }

    /// Takes one of the free times that the card offers.
    func use(_ time: Date, for card: Card, in message: UUID, _ model: AppModel) {
        guard state(card.id, message) == .waiting, let proposal = card.proposal.at(time, in: .current) else { return }
        update(message) { message in
            if let index = message.cards.firstIndex(where: { $0.id == card.id }) { message.cards[index].proposal = proposal }
        }
        checkAgain(message, model)
    }

    /// The cards of an answer may stand in each other's way, so a change to one is checked for all.
    private func checkAgain(_ message: UUID, _ model: AppModel) {
        guard let waiting = messages.first(where: { $0.id == message })?.cards.filter({ $0.state == .waiting }), !waiting.isEmpty else { return }
        let new = model.assistantCards(waiting.map(\.proposal))
        update(message) { message in
            for (old, new) in zip(waiting, new) {
                guard let index = message.cards.firstIndex(where: { $0.id == old.id }) else { continue }
                message.cards[index].detail = new.detail
                message.cards[index].warning = new.warning
                message.cards[index].times = new.times
            }
        }
    }

    func undo(_ card: Card, in message: UUID, _ model: AppModel) async {
        guard case .saved(let entry) = state(card.id, message) else { return }
        set(.saving, card.id, message)
        if let problem = await model.undoAssistant(entry) {
            set(.saved(entry), card.id, message)
            model.problem = problem
        } else {
            set(.undone, card.id, message)
        }
    }

    private func state(_ card: UUID, _ message: UUID) -> Card.State? {
        messages.first { $0.id == message }?.cards.first { $0.id == card }?.state
    }

    private func isFailed(_ card: UUID, _ message: UUID) -> Bool {
        if case .failed = state(card, message) { true } else { false }
    }

    private func set(_ state: Card.State, _ card: UUID, _ message: UUID) {
        update(message) { message in
            if let index = message.cards.firstIndex(where: { $0.id == card }) { message.cards[index].state = state }
        }
    }

    private func update(_ id: UUID, _ change: (inout Message) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }
}

/// Ask: tell the app in your own words what to add, move or finish. Every
/// change is a card that waits for ✓. See AskReader.swift for what reads
/// the words, and Packages/Core Assistant.swift for what they become.
struct AskRoom: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    let session: AskSession
    /// While typing, the room bar makes place for the keyboard.
    @Binding var isTyping: Bool
    /// The field must not keep the keyboard on another room's page.
    let isActive: Bool
    @FocusState private var isFocused: Bool
    @State private var availability = AskReader.availability
    @State private var showsNotificationPriming = false
    /// A line of an answer that was tapped.
    @State private var opened: Opened?

    private enum Opened: Identifiable {
        case task(TaskItem), day(LocalDay)

        var id: String {
            switch self {
            case .task(let task): "task-\(task.id)"
            case .day(let day): "day-\(day.daysSinceEpoch)"
            }
        }
    }
    @AppStorage(AppSettings.notificationsEnabledKey) private var notificationsEnabled = false

    private static let examples = [
        "What should I do now?",
        "Summarize my week",
        "Add an event lunch with Mia on Friday from 1 to 2pm",
        "Add gym every Monday and Thursday at 6pm",
        "Find time for a 1 hour workout this week",
        "Do I have any conflicts this week?",
        "What can you do?"
    ]

    var body: some View {
        RoomFrame(title: "Ask") {
            conversation
                .safeAreaInset(edge: .bottom, spacing: 0) { field }
                .aboveKeyboard()
        }
        .onChange(of: isFocused) { _, focused in isTyping = focused }
        .onChange(of: isActive) { _, active in
            if active { availability = AskReader.availability } else { isFocused = false }
        }
        // Apple Intelligence may have been turned on in the meantime.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { availability = AskReader.availability }
        }
        .sheet(item: $opened) { opened in
            switch opened {
            case .task(let task):
                TaskEditorSheet(task: task, booking: model.taskRow(task.id).flatMap(model.booking))
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            case .day(let day):
                DaySheet(day: day)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showsNotificationPriming) {
            NotificationPrimingSheet {
                notificationsEnabled = true
                model.refreshNotifications()
            }
        }
    }

    // MARK: Parts

    private var conversation: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    if session.messages.isEmpty { welcome }
                    ForEach(session.messages) { message in
                        messageView(message).id(message.id)
                    }
                }
                .padding(.horizontal, Spacing.screenInset)
                .padding(.vertical, Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: session.messages.last?.answer) { showLast(reader) }
            .onChange(of: session.messages.count) { showLast(reader) }
        }
    }

    private func showLast(_ reader: ScrollViewProxy) {
        guard let last = session.messages.last?.id else { return }
        withAnimation(Motion.smooth(reduceMotion: reduceMotion)) { reader.scrollTo(last, anchor: .bottom) }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Ask me to sum up, find or plan things, or tell me what to add, move, finish or delete. I warn you when things overlap, and you approve every change.")
                .font(TypeScale.body)
                .foregroundStyle(Color.ink)
            Text("Your words stay on this iPhone.")
                .font(TypeScale.subhead)
                .foregroundStyle(Color.secondaryText)
            if Look.isGlow { glowExamples } else { paperExamples }
            if availability != .ready { unavailable }
        }
    }

    private var glowExamples: some View {
        GlowGroup {
            ForEach(Self.examples, id: \.self) { example in
                Button {
                    session.draft = example
                    isFocused = true
                } label: {
                    HStack(spacing: Spacing.m) {
                        Text(example)
                            .font(TypeScale.body)
                            .foregroundStyle(Color.ink)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right")
                            .font(TypeScale.icon(12))
                            .foregroundStyle(Color.secondaryText)
                            .accessibilityHidden(true)
                    }
                    .padding(.vertical, Spacing.s)
                    .frame(minHeight: 54)
                }
                .buttonStyle(GlowRowButtonStyle())
                .accessibilityHint("Puts this in the text field")
            }
        }
        .padding(.top, Spacing.s)
    }

    private var paperExamples: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ForEach(Self.examples, id: \.self) { example in
                Button {
                    session.draft = example
                    isFocused = true
                } label: {
                    Text(example)
                        .font(TypeScale.callout)
                        .foregroundStyle(Color.ink)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, Spacing.l)
                        .frame(minHeight: 44)
                        .background(Color.card, in: Capsule())
                        .overlay { Capsule().strokeBorder(Color.hairline, lineWidth: 1) }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Puts this in the text field")
            }
        }
    }

    /// Short sentences work without it.
    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Short sentences like these work now. For freer ones:")
                .foregroundStyle(Color.ink)
            Text(availability.text)
                .foregroundStyle(Color.secondaryText)
        }
        .font(TypeScale.subhead)
        .padding(.top, Spacing.s)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ask-unavailable")
    }

    private func messageView(_ message: AskSession.Message) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            question(message.question)
                .padding(.leading, 48)
                .frame(maxWidth: .infinity, alignment: .trailing)
            if let answer = message.answer {
                Text(answer)
                    .font(TypeScale.body)
                    .foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ProgressView()
                    .accessibilityLabel("Reading")
            }
            if message.needsWorkingHours {
                Button("Use Monday–Friday, 9–5") {
                    Task { await session.useUsualHours(for: message, model) }
                }
                .buttonStyle(PrimaryPillButtonStyle())
                .accessibilityIdentifier("ask-usual-hours")
            }
            ForEach(message.sections) { section in
                sectionView(section)
            }
            let waiting = message.cards.count { $0.state == .waiting }
            let canApproveAll = waiting > 1 && !message.isChoice
            if Look.isGlow {
                if !message.cards.isEmpty { glowCards(message, approveAll: canApproveAll ? waiting : nil) }
            } else {
                ForEach(message.cards) { card in
                    cardView(card, in: message.id)
                }
            }
            if canApproveAll, !Look.isGlow {
                Button("Approve all \(waiting)") {
                    Task { await session.approveAll(in: message.id, model) }
                }
                .buttonStyle(PrimaryPillButtonStyle())
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("ask-approve-all")
            }
        }
    }

    /// What you said: sunken in Glow, like everything that is written.
    @ViewBuilder
    private func question(_ text: String) -> some View {
        if Look.isGlow {
            Text(text)
                .font(TypeScale.body)
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 18)
                .padding(.vertical, 13)
                .background { GlowSunken(radius: 24) }
        } else {
            Text(text)
                .font(TypeScale.body)
                .foregroundStyle(Color.page)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.ink, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    /// All changes of an answer in one card.
    private func glowCards(_ message: AskSession.Message, approveAll count: Int?) -> some View {
        GlowGroup {
            ForEach(message.cards) { card in
                cardContent(card, in: message.id)
                    .padding(.vertical, 9)
                    .opacity(isOut(card) ? 0.55 : 1)
                    .animation(Motion.smooth(reduceMotion: reduceMotion), value: card.state)
            }
            if let count {
                Button {
                    Task { await session.approveAll(in: message.id, model) }
                } label: {
                    Text("Approve all \(count)")
                        .font(TypeScale.bodySemibold)
                        .foregroundStyle(GlowColor.link)
                        .frame(maxWidth: .infinity, minHeight: 54)
                }
                .buttonStyle(GlowRowButtonStyle())
                .accessibilityIdentifier("ask-approve-all")
            }
        }
    }

    private func isOut(_ card: AskSession.Card) -> Bool {
        card.state == .dismissed || card.state == .undone
    }

    @ViewBuilder
    private func lineView(_ line: AskAnswer.Line) -> some View {
        if let target = line.target {
            Button { open(target) } label: { lineLabel(line) }
                .buttonStyle(.plain)
                .accessibilityHint("Opens it")
        } else {
            lineLabel(line)
        }
    }

    private func open(_ target: AskAnswer.Target) {
        isFocused = false
        switch target {
        case .task(let id): if let task = model.taskRow(id)?.task { opened = .task(task) }
        case .day(let day): opened = .day(day)
        }
    }

    private func lineLabel(_ line: AskAnswer.Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Image(systemName: line.isDone ? "checkmark.circle" : line.symbol)
                .font(TypeScale.subhead)
                .foregroundStyle(Color.secondaryText)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(line.title)
                .font(TypeScale.callout)
                .strikethrough(line.isDone)
                .foregroundStyle(line.isDone ? Color.secondaryText : Color.ink)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let detail = line.detail {
                Text(detail)
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
            }
        }
        .frame(minHeight: Look.isGlow ? 48 : line.target == nil ? nil : 32)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(line.isDone ? "Done" : "")
    }

    @ViewBuilder
    private func sectionView(_ section: AskAnswer.Section) -> some View {
        if Look.isGlow { glowSection(section) } else { paperSection(section) }
    }

    private func glowSection(_ section: AskAnswer.Section) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title = section.title {
                SectionHeader(title: title).accessibilityAddTraits(.isHeader)
            }
            GlowGroup {
                ForEach(section.lines) { lineView($0) }
                if section.more > 0 {
                    Text("and \(section.more) more")
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.secondaryText)
                        .frame(minHeight: 48)
                }
            }
        }
    }

    private func paperSection(_ section: AskAnswer.Section) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if let title = section.title {
                Text(title)
                    .font(TypeScale.subheadSemibold)
                    .foregroundStyle(Color.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(section.lines) { line in
                lineView(line)
            }
            if section.more > 0 {
                Text("and \(section.more) more")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            }
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private func cardView(_ card: AskSession.Card, in message: UUID) -> some View {
        cardContent(card, in: message)
            .padding(Spacing.m)
            .cardSurface()
            .opacity(isOut(card) ? 0.55 : 1)
            .animation(Motion.smooth(reduceMotion: reduceMotion), value: card.state)
    }

    private func cardContent(_ card: AskSession.Card, in message: UUID) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.m) {
                if !Look.isGlow {
                    Image(systemName: card.symbol)
                        .font(TypeScale.icon(.row))
                        .foregroundStyle(Color.ink)
                        .frame(width: 34, height: 34)
                        .background(Color.pill, in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title)
                        .font(TypeScale.bodyMedium)
                        .foregroundStyle(Color.ink)
                    Text(card.detail)
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                controls(card, in: message)
            }
            if case .failed(let text) = card.state {
                Text(text).font(TypeScale.subhead).foregroundStyle(Color.overdue)
            } else if card.state == .waiting, let warning = card.warning {
                Text(warning).font(TypeScale.subhead).foregroundStyle(Color.overdue)
                if !card.times.isEmpty { freeTimes(card, in: message) }
            }
            if card.isReminder, showsNotificationHint(card) {
                Button("Notifications are off, so it cannot remind you. Turn them on") {
                    showsNotificationPriming = true
                }
                .font(TypeScale.subheadSemibold)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44)
            }
        }
    }

    private func freeTimes(_ card: AskSession.Card, in message: UUID) -> some View {
        HStack(spacing: Spacing.s) {
            Text("Free at")
                .font(TypeScale.subhead)
                .foregroundStyle(Color.secondaryText)
            ForEach(card.times, id: \.self) { time in
                let text = time.formatted(date: .omitted, time: .shortened)
                Button(text) { session.use(time, for: card, in: message, model) }
                    .buttonStyle(FreeTimeButtonStyle())
                    .accessibilityLabel("Use \(text) for \(card.title)")
            }
        }
    }

    private func showsNotificationHint(_ card: AskSession.Card) -> Bool {
        guard !notificationsEnabled || !NotificationManager.shared.isAuthorized else { return false }
        return switch card.state {
        case .waiting, .saving, .saved: true
        case .dismissed, .undone, .failed: false
        }
    }

    @ViewBuilder
    private func controls(_ card: AskSession.Card, in message: UUID) -> some View {
        switch card.state {
        case .waiting, .failed:
            HStack(spacing: 0) {
                circle("xmark", "Leave out \(card.title)", isPrimary: false) { session.dismiss(card, in: message, model) }
                circle("checkmark", "Approve \(card.title)", isPrimary: true) {
                    Task { await session.approve(card, in: message, model) }
                }
            }
        case .saving:
            ProgressView().frame(width: 44, height: 44)
        case .saved:
            Button("Undo") { Task { await session.undo(card, in: message, model) } }
                .font(TypeScale.calloutSemibold)
                .foregroundStyle(Look.isGlow ? GlowColor.link : Color.ink)
                .frame(minWidth: 52, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
                .accessibilityLabel("Undo \(card.title)")
        case .dismissed:
            Text("Left out").font(TypeScale.subhead).foregroundStyle(Color.secondaryText)
        case .undone:
            Text("Undone").font(TypeScale.subhead).foregroundStyle(Color.secondaryText)
        }
    }

    @ViewBuilder
    private func circle(_ symbol: String, _ label: String, isPrimary: Bool, action: @escaping () -> Void) -> some View {
        if Look.isGlow {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: isPrimary ? .regular : .light))
                    .foregroundStyle(isPrimary ? GlowColor.link : Color.secondaryText)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(GlowFlatButtonStyle(radius: 15))
            .accessibilityLabel(label)
        } else {
            paperCircle(symbol, label, isPrimary: isPrimary, action: action)
        }
    }

    private func paperCircle(_ symbol: String, _ label: String, isPrimary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(TypeScale.captionBold)
                .foregroundStyle(isPrimary ? Color.page : Color.ink)
                .frame(width: 34, height: 34)
                .background(isPrimary ? Color.ink : Color.pill, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var field: some View {
        @Bindable var session = session
        return HStack(alignment: .bottom, spacing: Spacing.s) {
            TextField("Ask or tell me what to do", text: $session.draft, axis: .vertical)
                .font(TypeScale.body)
                .lineLimit(1...5)
                .focused($isFocused)
                .padding(.vertical, 11)
                .accessibilityIdentifier("ask-field")
            Button {
                isFocused = false
                Task { await session.send(model) }
            } label: {
                sendIcon
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel("Send")
            .accessibilityIdentifier("ask-send")
        }
        .padding(.leading, Spacing.l)
        .padding(.vertical, Look.isGlow ? 4 : 0)
        .background { fieldSurface }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .background { fieldBackdrop }
    }

    @ViewBuilder
    private var sendIcon: some View {
        if Look.isGlow {
            Image(systemName: "arrow.up")
                .font(.system(size: 19, weight: .light))
                .foregroundStyle(canSend ? GlowColor.link : Color.secondaryText)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        } else {
            Image(systemName: "arrow.up")
                .font(TypeScale.calloutSemibold)
                .foregroundStyle(Color.page)
                .frame(width: 34, height: 34)
                .background(Color.ink.opacity(canSend ? 1 : 0.35), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
    }

    @ViewBuilder
    private var fieldSurface: some View {
        if Look.isGlow {
            GlowSunken(radius: 24)
        } else {
            let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)
            shape.fill(Color.card)
            shape.strokeBorder(Color.hairlineStrong, lineWidth: 1)
        }
    }

    /// The conversation fades out before it reaches the field.
    @ViewBuilder
    private var fieldBackdrop: some View {
        if Look.isGlow {
            LinearGradient(
                stops: [.init(color: GlowColor.pageDeep.opacity(0), location: 0), .init(color: GlowColor.pageDeep, location: 0.4)],
                startPoint: .top, endPoint: .bottom
            )
            .padding(.top, -24)
            .allowsHitTesting(false)
        } else {
            Color.page.ignoresSafeArea()
        }
    }

    private var canSend: Bool {
        !session.isReading && !session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// A free time to use instead of one that overlaps.
private struct FreeTimeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(TypeScale.subheadSemibold)
            .foregroundStyle(Look.isGlow ? GlowColor.link : Color.ink)
            .padding(.horizontal, Spacing.m)
            .frame(minHeight: 32)
            .background {
                if Look.isGlow {
                    GlowBuried(radius: 13).opacity(configuration.isPressed ? 1 : 0)
                } else {
                    Capsule().fill(Color.pill)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}
