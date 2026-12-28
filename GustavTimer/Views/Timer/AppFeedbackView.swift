import SwiftUI

struct AppFeedbackView: View {
    let source: PresentationSource
    let onReview: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppPreferences.Key.completedTimerCount) private var completedCount = 0
    @State private var step: Step = .question
    @State private var message = ""
    @State private var sending = false
    @State private var failure: AppFeedback.Failure?
    @FocusState private var focused: Bool

    private enum Step {
        case question, form, sent, review
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    switch step {
                    case .question, .review:
                        question
                    case .form:
                        form
                    case .sent:
                        Image(systemName: "checkmark.circle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.green)
                        Text("REVIEW_SENT").font(.title2.bold())
                        Button("DONE") { dismiss() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .multilineTextAlignment(.center)
                .padding(24)
                .controlSize(.large)
            }
            .toolbar {
                if step == .form {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("CANCEL") { dismiss() }.disabled(sending)
                    }
                }
            }
        }
        .interactiveDismissDisabled(sending)
        .onAppear { track(.feedbackPromptShown) }
        .onDisappear {
            if step == .question || step == .form {
                track(.feedbackDismissed, ["step": step == .question ? "question" : "form"])
            }
        }
    }

    private var question: some View {
        Group {
            Text("REVIEW_QUESTION").font(.title2.bold())
            HStack(spacing: 16) {
                Button {
                    track(.feedbackAnswered, ["answer": "yes"])
                    step = .review
                    onReview(completedCount)
                    dismiss()
                } label: {
                    Text("REVIEW_YES").frame(maxWidth: .infinity)
                }
                Button {
                    track(.feedbackAnswered, ["answer": "no"])
                    step = .form
                } label: {
                    Text("REVIEW_NO").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            Button("REVIEW_LATER") { dismiss() }
        }
    }

    private var form: some View {
        let feedback = AppFeedback(message)
        return Group {
            Text("REVIEW_IMPROVE").font(.title2.bold())
            TextField("REVIEW_MESSAGE", text: $message, axis: .vertical)
                .lineLimit(3...6)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .focused($focused)
                .disabled(sending)
                .onAppear {
                    track(.feedbackFormShown)
                    focused = true
                }
                .onChange(of: message) { failure = nil }
            if message.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count > AppFeedback.maxLength {
                Text("REVIEW_TOO_LONG").foregroundStyle(.red)
            } else if let failure {
                Text(failure == .rateLimited ? LocalizedStringKey("REVIEW_LIMIT") : "REVIEW_ERROR")
                    .foregroundStyle(.red)
            } else {
                Text("REVIEW_PRIVATE").font(.footnote).foregroundStyle(.secondary)
            }
            Button {
                guard let feedback, !sending else { return }
                sending = true
                focused = false
                failure = nil
                track(.feedbackSending)
                Task {
                    defer { sending = false }
                    do {
                        try await feedback.send()
                        track(.feedbackSent)
                        step = .sent
                    } catch {
                        let reason = error as? AppFeedback.Failure ?? .network
                        failure = reason
                        track(.feedbackFailed, ["reason": reason.rawValue])
                    }
                }
            } label: {
                if sending {
                    ProgressView()
                } else {
                    Text("REVIEW_SEND").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(feedback == nil || sending)
        }
    }

    private func track(_ signal: AnalyticsSignal, _ parameters: [String: String] = [:]) {
        let common = source.feedbackParameters(count: completedCount)
        Analytics.send(signal, parameters: common.merging(parameters) { current, _ in current })
    }
}
