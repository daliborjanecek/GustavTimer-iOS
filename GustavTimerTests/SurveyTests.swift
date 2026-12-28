import Foundation
import Testing
@testable import GustavTimer

struct SurveyTests {
    private let fixture = """
    {"id":123,"revision":"r1","title":"Test","allowRating":true,"questions":[
      {"id":"q1","text":"Spokojenost?","type":"yesno","required":true,"options":[],"parent":"","equals":""},
      {"id":"q2","text":"Co dál?","type":"choice","required":true,"options":["A","B"],"parent":"q1","equals":"no"},
      {"id":"q3","text":"Proč?","type":"text","required":true,"options":[],"parent":"q2","equals":"0"},
      {"id":"q4","text":"NPS","type":"nps","required":false,"options":[],"parent":"","equals":""},
      {"id":"q5","text":"Emoce","type":"emoji","required":false,"options":[],"parent":"","equals":""}
    ]}
    """

    @Test func branchesDiscardStaleAnswers() throws {
        let survey = try JSONDecoder().decode(Survey.self, from: Data(fixture.utf8))
        #expect(survey.isValid)
        #expect(survey.submission([:]) == nil)
        #expect(survey.submission(["q1": "no", "q2": "0", "q3": " "]) == nil)
        #expect(survey.submission(["q1": "no", "q2": "1"]) != nil)
        let stale = ["q1": "yes", "q2": "0", "q3": "secret"]
        #expect(survey.visible(stale).map(\.id) == ["q1", "q4", "q5"])
        #expect(survey.submission(stale) == ["q1": "yes"])
        #expect(survey.submission(["q1": "yes", "q4": "0", "q5": "5"]) != nil)
        #expect(survey.submission(["q1": "yes", "q4": "11"]) == nil)
        #expect(survey.submission(["q1": "yes", "q5": "0"]) == nil)
    }

    @Test func contentIndexIsOptionalAndTargeted() throws {
        let data = Data("""
        {"schemaVersion":1,"banners":[],"links":[],"backgrounds":[],"surveys":[
          {"id":123,"revision":"r1","language":"cs","minAppVersion":"2.5","maxAppVersion":"3.0",
           "startAt":null,"endAt":null,"automatic":true,"minCompleted":4,"sample":100}
        ]}
        """.utf8)
        let config = try RemoteContentConfig.decode(data)
        let offer = try #require(config.surveys.first)
        #expect(offer.isAvailable(language: "cs", at: Date(), appVersion: "2.5.0"))
        #expect(!offer.isAvailable(language: "cs", at: Date(), appVersion: "3.0"))
        #expect(!offer.isAvailable(language: "en", at: Date(), appVersion: "2.5"))
        let old = Data(#"{"schemaVersion":1,"banners":[],"links":[],"backgrounds":[]}"#.utf8)
        #expect(try RemoteContentConfig.decode(old).surveys.isEmpty)
    }

    @Test func automaticSchedule() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = SurveyHistory(defaults: defaults)
        let now = Date()
        func offer(_ id: Int) -> SurveyOffer {
            SurveyOffer(id: id, language: nil, startAt: nil, endAt: nil, minAppVersion: nil,
                        maxAppVersion: nil, automatic: true, minCompleted: 4, sample: 100, revision: "r1")
        }
        #expect(!history.eligible(offer(1), completed: 3, now: now))
        #expect(history.eligible(offer(1), completed: 4, now: now))
        #expect(!history.eligible(offer(1), completed: 5, now: now))
        history.shown(1, source: .automatic, now: now)
        #expect(!history.eligible(offer(2), completed: 6, now: now))
        let later = now.addingTimeInterval(60 * 86400)
        #expect(!history.eligible(offer(1), completed: 6, now: later))
        #expect(history.eligible(offer(2), completed: 6, now: later))
        history.submitted(2)
        #expect(!history.eligible(offer(2), completed: 6, now: later))
    }

    @MainActor
    @Test func separatesRatingAndSurvey() throws {
        let model = TimerViewModel()
        var links: [PresentationSource] = []
        var sheets: [AppSheet] = []
        model.onOpenReviewLink = { links.append($0) }
        model.onPresentSheet = { sheets.append($0) }
        model.handleDeepLink(url: AppScreen.review.url, source: .settings)
        #expect(links == [.settings])
        #expect(sheets.isEmpty)
        let url = try #require(URL(string: "gustavtimerapp://survey/123"))
        #expect(RemoteContentPolicy.isOpenable(url))
        model.handleDeepLink(url: url, source: .banner)
        #expect(sheets == [.survey(123, .banner, nil)])
        #expect(links == [.settings])
        for path in ["0", "-1", "123/extra", "name"] {
            let invalid = try #require(URL(string: "gustavtimerapp://survey/" + path))
            #expect(SharedTimerLink.route(url: invalid) == nil)
        }
    }
}
