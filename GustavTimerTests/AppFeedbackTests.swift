import Foundation
import Testing
@testable import GustavTimer

struct AppFeedbackTests {
    @MainActor
    @Test func feedbackLinkPreservesSource() throws {
        let url = try #require(URL(string: "gustavtimerapp://settings/feedback"))
        let model = TimerViewModel()
        var sheets: [AppSheet] = []
        model.onPresentSheet = { sheets.append($0) }
        model.handleDeepLink(url: url, source: .settings)
        model.handleDeepLink(url: url, source: .banner)
        model.handleDeepLink(url: url)
        #expect(sheets == [.feedback(.settings), .feedback(.banner), .feedback(.external)])
    }

    @Test func feedbackEventsIdentifySource() {
        for source in [PresentationSource.automatic, .settings, .banner, .external] {
            #expect(source.feedbackParameters(count: 5) == ["completed_count": "5", "source": source.rawValue])
        }
    }

    @Test func validatesUnicodeLengthAfterTrimming() {
        #expect(AppFeedback("  \n\t") == nil)
        let limit = String(repeating: "🏃", count: 1000)
        #expect(AppFeedback(" \(limit)\n")?.message == limit)
        #expect(AppFeedback(limit + "a") == nil)
    }

    @Test func sendsOnlyMessage() throws {
        let feedback = try #require(AppFeedback("  Více\nintervalů! "))
        let request = try feedback.request()
        #expect(request.url?.absoluteString == "https://www.gustavtraining.com/wp-json/gustav-timer/v1/feedback")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let data = try #require(request.httpBody)
        let body = try JSONDecoder().decode([String: String].self, from: data)
        #expect(body == ["message": "Více\nintervalů!"])
    }

    @Test func requiresConfirmedWrite() throws {
        try AppFeedback.validate(status: 201, data: Data(#"{"saved":true}"#.utf8))
        #expect(throws: AppFeedback.Failure.server) {
            try AppFeedback.validate(status: 201, data: Data(#"{"saved":false}"#.utf8))
        }
        #expect(throws: AppFeedback.Failure.server) {
            try AppFeedback.validate(status: 200, data: Data())
        }
        #expect(throws: AppFeedback.Failure.rateLimited) {
            try AppFeedback.validate(status: 429, data: Data())
        }
        #expect(throws: AppFeedback.Failure.rejected) {
            try AppFeedback.validate(status: 400, data: Data())
        }
    }
}
