import SwiftUI

// MARK: - Messages where the user is looking
//
// Problems, questions and Undo belong to the model, but only one place on
// screen can show them: a sheet covers whatever the rooms present behind
// it. So the rooms and every sheet that changes data are a feedback host,
// and the one opened last shows the message.

extension View {
    /// - Parameter showsUndo: False for the rooms, which place the undo
    ///   toast above their own bar.
    func feedbackHost(showsUndo: Bool = true) -> some View {
        modifier(FeedbackHost(showsUndo: showsUndo))
    }
}

private struct FeedbackHost: ViewModifier {
    let showsUndo: Bool
    @Environment(AppModel.self) private var model
    @State private var id = UUID()

    func body(content: Content) -> some View {
        let isInFront = model.feedbackHosts.last == id
        let problem = model.problem
        let question = model.question
        content
            .overlay(alignment: .bottom) {
                if isInFront, showsUndo, let offer = model.undoOffer {
                    UndoToastView(offer: offer) {
                        Task { await model.undoLast() }
                    } dismiss: {
                        model.dismissUndo()
                    }
                    .id(offer.id)
                    .padding(20)
                    .transition(.opacity)
                }
            }
            .alert(
                "Problem",
                isPresented: Binding(
                    get: { isInFront && problem != nil },
                    set: { if !$0 { model.problem = nil } }
                )
            ) {
                Button("OK") {}
            } message: {
                Text(problem ?? "")
            }
            .alert(
                question?.title ?? "",
                isPresented: Binding(
                    get: { isInFront && model.asksQuestion },
                    set: { if !$0 { model.asksQuestion = false } }
                )
            ) {
                Button(question?.confirmTitle ?? "OK") { model.answerQuestion(true) }
                Button("Cancel", role: .cancel) { model.answerQuestion(false) }
            } message: {
                Text(question?.message ?? "")
            }
            .onAppear { model.feedbackHostAppeared(id) }
            .onDisappear { model.feedbackHostDisappeared(id) }
    }
}
