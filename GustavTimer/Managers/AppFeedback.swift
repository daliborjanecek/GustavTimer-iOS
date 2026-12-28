import Foundation

/// Zpráva je určená výhradně pro soukromé API. Do analytiky jde jen výsledek.
struct AppFeedback: Encodable {
    static let maxLength = 1000
    let message: String

    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.unicodeScalars.count <= Self.maxLength else { return nil }
        message = trimmed
    }

    enum Failure: String, Error {
        case network, rejected, server
        case rateLimited = "rate_limited"
    }

    func request() throws -> URLRequest {
        var request = URLRequest(url: AppConfig.feedbackURL, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(self)
        return request
    }

    static func validate(status: Int, data: Data) throws {
        struct Receipt: Decodable { let saved: Bool }

        switch status {
        case 201:
            guard let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
                  receipt.saved else { throw Failure.server }
        case 429: throw Failure.rateLimited
        case 400..<500: throw Failure.rejected
        default: throw Failure.server
        }
    }

    func send() async throws {
        let (data, response) = try await URLSession.shared.data(for: request())
        guard let http = response as? HTTPURLResponse else { throw Failure.server }
        try Self.validate(status: http.statusCode, data: data)
    }
}
