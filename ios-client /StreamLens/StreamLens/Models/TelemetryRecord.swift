import Foundation

struct TelemetryRecord: Identifiable, Decodable {
    let videoId: String
    let startupTimeSeconds: Double
    let indicatedBitrateKbps: Double
    let observedBitrateKbps: Double
    let stallCount: Int
    let createdAt: String

    var id: String { "\(videoId)_\(createdAt)" }
}
