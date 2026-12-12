import Foundation

struct SubtitleCue: Identifiable, Decodable, Hashable {
    let id: Int
    let startSeconds: Double
    let endSeconds: Double
    let text: String
}
