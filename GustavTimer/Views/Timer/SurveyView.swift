import SwiftUI

struct SurveyView: View {
    let id: Int
    let source: PresentationSource
    let loaded: Survey?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var survey: Survey?
    @State private var answers: [String: String] = [:]
    @State private var failure: SurveyAPI.Failure?
    @State private var sending = false
    @State private var submitted = false
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            Group {
                if let survey {
                    if submitted {
                        thankYou(survey)
                    } else {
                        form(survey)
                    }
                } else if let failure {
                    VStack(spacing: 20) {
                        failureLabel(failure)
                        Button("SURVEY_RETRY") { attempt += 1 }
                    }
                    .multilineTextAlignment(.center)
                    .padding()
                } else {
                    ProgressView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if submitted {
                        Button("DONE") { dismiss() }
                    } else {
                        Button("CANCEL") { dismiss() }.disabled(sending)
                    }
                }
            }
        }
        .interactiveDismissDisabled(sending)
        .task(id: attempt) { await load() }
        .onDisappear {
            if survey != nil && !submitted { track(.surveyDismissed) }
        }
    }

    private func load() async {
        guard survey == nil else { return }
        failure = nil
        do {
            let item: Survey
            if let loaded { item = loaded } else { item = try await SurveyAPI.load(id) }
            guard !Task.isCancelled else { return }
            survey = item
            SurveyHistory().shown(id, source: source)
            track(.surveyShown)
            // Nezávislé na odeslání odpovědi a životnosti sheetu.
            Task { try? await SurveyAPI.post(item, source: source) }
        } catch {
            if !Task.isCancelled { failed(error, phase: "load") }
        }
    }

    private func form(_ survey: Survey) -> some View {
        let submission = survey.submission(answers)
        return Form {
            Section {
                Text(verbatim: survey.title).font(.title2.bold())
            } footer: {
                Text("SURVEY_INFO")
            }
            ForEach(survey.visible(answers)) { question in
                Section {
                    Text(verbatim: question.text + (question.required ? " *" : "")).font(.headline)
                    input(question, survey: survey)
                }
                .disabled(sending)
            }
            Section {
                if let failure { failureLabel(failure) }
                Button {
                    if let submission, !sending {
                        sending = true
                        failure = nil
                        Task { await send(survey, values: submission) }
                    }
                } label: {
                    if sending {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("REVIEW_SEND").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(sending || submission == nil)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder private func input(_ q: SurveyQuestion, survey: Survey) -> some View {
        let current = answers[q.id] ?? ""
        if q.type == .text {
            TextField("REVIEW_MESSAGE", text: Binding(
                get: { answers[q.id] ?? "" },
                set: { answers[q.id] = $0; failure = nil }
            ), axis: .vertical)
            .lineLimit(2...6)
            if current.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count > AppFeedback.maxLength {
                Text("REVIEW_TOO_LONG").foregroundStyle(.red)
            }
        } else {
            let columns = q.type == .choice ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: q.type == .yesno ? 100 : 46))]
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(q.choices, id: \.key) { choice in
                    let selected = current == choice.key
                    Button {
                        answers[q.id] = selected && !q.required ? nil : choice.key
                        let visible = Set(survey.visible(answers).map(\.id))
                        answers = answers.filter { visible.contains($0.key) }
                        failure = nil
                        track(.surveyAnswered, ["question_id": q.id, "answer": answers[q.id] ?? "cleared"])
                    } label: {
                        Text(verbatim: choice.label)
                            .font(q.type == .emoji ? .title2 : .body)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .padding(.horizontal, 3)
                            .background(selected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Color.accentColor : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func send(_ item: Survey, values: [String: String]) async {
        defer { sending = false }
        do {
            try await SurveyAPI.post(item, source: source, answers: values)
            SurveyHistory().submitted(id)
            let comment = item.questions.contains { $0.type == .text && values[$0.id] != nil }
            track(.surveySubmitted, ["has_comment": Analytics.boolValue(comment)])
            answers.removeAll()
            submitted = true
        } catch {
            failed(error, phase: "submit")
        }
    }

    private func thankYou(_ item: Survey) -> some View {
        VStack(spacing: 24) {
            Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
            Text("REVIEW_SENT").font(.title2.bold())
            // Stejná nabídka pro všechny. Žádné automatické volání StoreKitu.
            if item.allowRating, let url = URL(string: AppConfig.reviewURL) {
                Button("SURVEY_RATE") {
                    track(.surveyRateTapped)
                    openURL(url)
                }
                .buttonStyle(.bordered)
            }
        }
        .multilineTextAlignment(.center)
        .padding()
    }

    private func failed(_ error: Error, phase: String) {
        let reason = error as? SurveyAPI.Failure ?? .network
        failure = reason
        track(.surveyFailed, ["phase": phase, "reason": reason.rawValue])
    }

    private func failureLabel(_ reason: SurveyAPI.Failure) -> some View {
        switch reason {
        case .unavailable: return Text("SURVEY_UNAVAILABLE")
        case .rateLimited: return Text("REVIEW_LIMIT")
        default: return Text("SURVEY_ERROR")
        }
    }

    private func track(_ signal: AnalyticsSignal, _ values: [String: String] = [:]) {
        var parameters = values
        parameters["survey_id"] = String(id)
        parameters["source"] = source.rawValue
        Analytics.send(signal, parameters: parameters)
    }
}
