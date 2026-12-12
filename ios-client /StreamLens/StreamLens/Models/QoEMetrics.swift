
import Foundation

struct QoEMetrics: Codable {
    var startupTimeSeconds: Double = 0.0
    var indicatedBitrateKbps: Double = 0.0
    var observedBitrateKbps: Double = 0.0
    var stallCount: Int = 0
}
