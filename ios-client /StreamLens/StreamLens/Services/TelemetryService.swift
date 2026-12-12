import Foundation

struct TelemetryPayload: Encodable {
    let video_id: String
    let startup_time_seconds: Double
    let indicated_bitrate_kbps: Double
    let observed_bitrate_kbps: Double
    let stall_count: Int
}

struct TelemetryService {
    let baseURL: String

    private var cleanedBaseURL: String {
        baseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    func send(videoId: String, metrics: QoEMetrics) async throws {
        guard let url = URL(string: "\(cleanedBaseURL)/api/telemetry") else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload = TelemetryPayload(
            video_id: videoId,
            startup_time_seconds: metrics.startupTimeSeconds,
            indicated_bitrate_kbps: metrics.indicatedBitrateKbps,
            observed_bitrate_kbps: metrics.observedBitrateKbps,
            stall_count: metrics.stallCount
        )
        request.httpBody = try JSONEncoder().encode(payload)

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    func fetchAll() async throws -> [TelemetryRecord] {
        guard let url = URL(string: "\(cleanedBaseURL)/api/telemetry") else {
            throw URLError(.badURL)
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode([TelemetryRecord].self, from: data)
    }
}
