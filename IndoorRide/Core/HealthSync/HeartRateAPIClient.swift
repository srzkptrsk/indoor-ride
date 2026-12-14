import Foundation

enum HeartRateAPIError: LocalizedError {
    case missingConfiguration
    case invalidURL
    case unauthorized
    case httpStatus(Int)
    case emptySamples
    case noTrackPoints

    var errorDescription: String? {
        switch self {
        case .missingConfiguration:
            "Set your Heart Rate API key in Settings (⌘,) first."
        case .invalidURL:
            "Invalid Heart Rate API Host URL. Check Settings (⌘,)."
        case .unauthorized:
            "Heart Rate API returned 401 Unauthorized. Check your API key in Settings (⌘,)."
        case .httpStatus(let code):
            "Heart Rate API request failed (HTTP \(code))."
        case .emptySamples:
            "No heart rate samples found for this workout window."
        case .noTrackPoints:
            "This workout has no timeline samples to attach heart rate data to."
        }
    }
}

enum HeartRateAPIClient {
    static func buildURL(host: String, from: Date, to: Date) -> URL? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty,
              var components = URLComponents(string: "\(trimmed)/api/heart-rate")
        else {
            return nil
        }

        components.queryItems = [
            URLQueryItem(name: "from", value: HeartRateTrackMerger.utcQueryTimestamp(from)),
            URLQueryItem(name: "to", value: HeartRateTrackMerger.utcQueryTimestamp(to)),
            URLQueryItem(name: "tz", value: "UTC")
        ]
        return components.url
    }

    static func fetchHeartRate(
        from: Date,
        to: Date,
        host: String,
        apiKey: String,
        session: URLSession = .shared
    ) async throws -> HeartRateAPIResponse {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw HeartRateAPIError.missingConfiguration
        }
        guard let url = buildURL(host: host, from: from, to: to) else {
            throw HeartRateAPIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw HeartRateAPIError.unauthorized
            }
            guard (200...299).contains(http.statusCode) else {
                throw HeartRateAPIError.httpStatus(http.statusCode)
            }
        }

        let decoded = try JSONDecoder().decode(HeartRateAPIResponse.self, from: data)
        guard !decoded.samples.isEmpty else {
            throw HeartRateAPIError.emptySamples
        }
        return decoded
    }
}
