import Foundation

/// Malý index v /content. Obsah dotazníku ověří server ještě při otevření.
struct SurveyOffer: RemoteContentItem, Decodable, Equatable {
    let id: Int
    let language: String?
    let startAt: Date?
    let endAt: Date?
    let minAppVersion: String?
    let maxAppVersion: String?
    let automatic: Bool
    let minCompleted: Int
    let sample: Int
    let revision: String
}

struct SurveyHistory {
    private let defaults: UserDefaults
    private let lastAutomatic = "survey.lastAutomatic"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func eligible(_ offer: SurveyOffer, completed: Int, now: Date) -> Bool {
        guard offer.automatic, completed >= offer.minCompleted, completed > 0,
              !completed.isMultiple(of: AppConfig.reviewPromptInterval),
              !defaults.bool(forKey: "survey.shown.\(offer.id)"),
              !defaults.bool(forKey: "survey.submitted.\(offer.id)") else { return false }
        if let last = defaults.object(forKey: lastAutomatic) as? Date,
           now.timeIntervalSince(last) < 60 * 86400 { return false }

        // Losujeme jednou pro daný dotazník, ne při každém tréninku.
        let key = "survey.sample.\(offer.id)"
        if defaults.object(forKey: key) == nil {
            defaults.set(Int.random(in: 1...100), forKey: key)
        }
        return defaults.integer(forKey: key) <= offer.sample
    }

    func shown(_ id: Int, source: PresentationSource, now: Date = Date()) {
        defaults.set(true, forKey: "survey.shown.\(id)")
        if source == .automatic { defaults.set(now, forKey: lastAutomatic) }
    }

    func submitted(_ id: Int) {
        defaults.set(true, forKey: "survey.submitted.\(id)")
    }
}

struct SurveyQuestion: Decodable, Identifiable, Hashable {
    enum Kind: String, Decodable { case yesno, emoji, nps, choice, text }
    let id: String
    let type: Kind
    let text: String
    let required: Bool
    let options: [String]
    let parent: String
    let equals: String

    struct Choice {
        let key: String
        let label: String
    }

    var choices: [Choice] {
        switch type {
        case .yesno:
            return [Choice(key: "yes", label: String(localized: "REVIEW_YES")),
                    Choice(key: "no", label: String(localized: "REVIEW_NO"))]
        case .emoji: return ["😞", "🙁", "😐", "🙂", "😍"].enumerated().map { Choice(key: String($0.offset + 1), label: $0.element) }
        case .nps: return (0...10).map { Choice(key: String($0), label: String($0)) }
        case .choice: return options.enumerated().map { Choice(key: String($0.offset), label: $0.element) }
        case .text: return []
        }
    }

    func accepts(_ value: String) -> Bool {
        type == .text ? AppFeedback(value) != nil : choices.contains { $0.key == value }
    }
}

struct Survey: Decodable, Hashable {
    let id: Int
    let revision: String
    let title: String
    let allowRating: Bool
    let questions: [SurveyQuestion]

    var isValid: Bool {
        guard id > 0, !title.isEmpty, !revision.isEmpty, (1...20).contains(questions.count) else { return false }
        var previous: [String: SurveyQuestion] = [:]
        for q in questions {
            guard !q.id.isEmpty, previous[q.id] == nil, !q.text.isEmpty,
                  q.type != .choice || (2...15).contains(q.options.count) else { return false }
            if !q.parent.isEmpty {
                guard let parent = previous[q.parent], parent.type != .text, parent.accepts(q.equals) else { return false }
            }
            previous[q.id] = q
        }
        return true
    }

    /// Změna předchozí volby odstraní také odpovědi v zanořených větvích.
    func visible(_ answers: [String: String]) -> [SurveyQuestion] {
        var visibleIDs = Set<String>()
        return questions.filter { q in
            guard q.parent.isEmpty || (visibleIDs.contains(q.parent) && answers[q.parent] == q.equals) else { return false }
            visibleIDs.insert(q.id)
            return true
        }
    }

    func submission(_ answers: [String: String]) -> [String: String]? {
        var result: [String: String] = [:]
        for q in visible(answers) {
            let value = (answers[q.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty && !q.required { continue }
            guard q.accepts(value) else { return nil }
            result[q.id] = value
        }
        return result.isEmpty ? nil : result
    }
}

enum SurveyAPI {
    enum Failure: String, Error { case unavailable, network, rateLimited, server }
    private static func endpoint(_ id: Int) -> URL {
        AppConfig.remoteContentURL.deletingLastPathComponent().appendingPathComponent("surveys/\(id)")
    }

    static func load(_ id: Int, revision: String? = nil) async throws -> Survey {
        let request = URLRequest(url: endpoint(id), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        let (data, response) = try await URLSession.shared.data(for: request)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              data.count <= RemoteContentPolicy.maxConfigBytes,
              let offer = try? decoder.decode(SurveyOffer.self, from: data),
              offer.isAvailable(language: RemoteContentLanguage.current, at: Date()),
              revision == nil || revision == offer.revision,
              let survey = try? decoder.decode(Survey.self, from: data),
              survey.id == id, survey.isValid else { throw Failure.unavailable }
        return survey
    }

    static func post(_ survey: Survey, source: PresentationSource, answers: [String: String]? = nil) async throws {
        struct Payload: Encodable {
            let revision: String
            let source: String
            let answers: [String: String]?
            let language = RemoteContentLanguage.current
            let appVersion = RemoteContentVersion.current
        }
        let url = endpoint(survey.id).appendingPathComponent(answers == nil ? "shown" : "responses")
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Payload(revision: survey.revision, source: source.rawValue, answers: answers))
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 429 { throw Failure.rateLimited }
        if status == 409 || status == 404 { throw Failure.unavailable }
        guard status == (answers == nil ? 200 : 201),
              (try? JSONDecoder().decode([String: Bool].self, from: data))?["saved"] == true else { throw Failure.server }
    }
}
