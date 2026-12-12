import Foundation

struct VideoItem: Identifiable, Decodable, Hashable {
    let videoId: String
    let title: String
    let streamPath: String
    let thumbnailPath: String?
    let createdAt: String?
    let status: String?
    let errorMessage: String?

    var id: String { videoId }
    var isABR: Bool { streamPath.contains("master.m3u8") }
    var isProcessing: Bool { status == "processing" }
    var isFailed: Bool { status == "failed" }
    var isReady: Bool { !isProcessing && !isFailed }
}
