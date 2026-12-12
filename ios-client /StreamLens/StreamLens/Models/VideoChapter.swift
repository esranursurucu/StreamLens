import Foundation

struct VideoChapter: Identifiable, Decodable, Hashable {
    let id: Int
    let videoId: String
    let title: String
    let summary: String
    let timestampSeconds: Double

    var formattedTime: String {
        let total = Int(timestampSeconds)
        let minutes = total / 60
        let seconds = total % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}
