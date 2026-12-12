import Foundation
import AVFoundation
import Combine

enum StreamQuality: String, CaseIterable, Identifiable {
    case auto = "Oto"
    case hd720 = "720p"
    case sd360 = "360p"

    var id: String { rawValue }

    var peakBitRate: Double {
        switch self {
        case .auto: return 0
        case .hd720: return 3_500_000
        case .sd360: return 1_100_000
        }
    }
}

enum PlaybackSpeed: Float, CaseIterable, Identifiable {
    case x075 = 0.75
    case x1 = 1.0
    case x125 = 1.25
    case x15 = 1.5
    case x2 = 2.0

    var id: Float { rawValue }

    var label: String {
        switch self {
        case .x075: return "0.75x"
        case .x1: return "1x"
        case .x125: return "1.25x"
        case .x15: return "1.5x"
        case .x2: return "2x"
        }
    }
}

@MainActor
final class PlayerViewModel: ObservableObject {
    @Published var player: AVPlayer
    @Published var metrics = QoEMetrics()
    @Published var telemetryStatus = "Henüz gönderilmedi"
    @Published var selectedQuality: StreamQuality = .auto
    @Published var selectedSpeed: PlaybackSpeed = .x1

    @Published var chapters: [VideoChapter] = []
    @Published var subtitles: [SubtitleCue] = []
    @Published var subtitlesEnabled = true
    @Published var activeSubtitleText: String?

    @Published var resumedFromSeconds: Double?
    @Published var isLoadingChapters = false
    @Published var isTranscribing = false
    @Published var chapterErrorMessage: String?

    let isABR: Bool
    private let baseURL: String
    private let videoId: String
    private let telemetryService: TelemetryService
    private let videoService = VideoService()

    private var monitorTask: Task<Void, Never>?
    private var subtitleTask: Task<Void, Never>?
    private var hasRestoredPosition = false

    private var resumeKey: String { "streamlens_resume_\(videoId)" }

    init(baseURL: String, video: VideoItem) {
        self.baseURL = baseURL
        self.videoId = video.videoId
        self.isABR = video.isABR
        self.telemetryService = TelemetryService(baseURL: baseURL)

        let cleanedBase = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let streamURL = URL(string: "\(cleanedBase)\(video.streamPath)")!
        self.player = AVPlayer(url: streamURL)
    }

    func startPlaybackAndMonitoring() {
        if !hasRestoredPosition {
            hasRestoredPosition = true
            let saved = UserDefaults.standard.double(forKey: resumeKey)
            if saved > 3.0 {
                let target = CMTime(seconds: saved, preferredTimescale: 600)
                player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                resumedFromSeconds = saved
            }
        }

        player.defaultRate = selectedSpeed.rawValue
        player.play()
        player.rate = selectedSpeed.rawValue
        startMonitoring()
    }

    func pauseAndSavePosition() {
        savePlaybackPosition()
        player.pause()
        stopMonitoring()
    }

    func startMonitoring() {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.updateMetrics()
                self?.savePlaybackPosition()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }

        subtitleTask?.cancel()
        subtitleTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.updateActiveSubtitle()
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    func stopMonitoring() {
        monitorTask?.cancel()
        monitorTask = nil
        subtitleTask?.cancel()
        subtitleTask = nil
    }

    func loadMediaMetadata() async {
        await loadChapters()
        await loadSubtitles()
    }

    func loadChapters() async {
        isLoadingChapters = true
        chapterErrorMessage = nil
        do {
            chapters = try await videoService.fetchChapters(baseURL: baseURL, videoId: videoId)
        } catch {
            chapterErrorMessage = "Bölümler yüklenemedi: \(error.localizedDescription)"
        }
        isLoadingChapters = false
    }

    func loadSubtitles() async {
        do {
            subtitles = try await videoService.fetchSubtitles(baseURL: baseURL, videoId: videoId)
            updateActiveSubtitle()
        } catch {
            subtitles = []
        }
    }

    func generateChapters() async {
        isTranscribing = true
        chapterErrorMessage = nil
        do {
            chapters = try await videoService.transcribeVideo(baseURL: baseURL, videoId: videoId)
            await loadSubtitles()
            if chapters.isEmpty {
                chapterErrorMessage = "Bu videoda konuşma tespit edilemedi."
            }
        } catch {
            chapterErrorMessage = "Analiz başarısız: \(error.localizedDescription)"
        }
        isTranscribing = false
    }

    func seek(to seconds: Double) {
        let targetTime = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
        player.rate = selectedSpeed.rawValue
    }

    func skip(by delta: Double) {
        let current = player.currentTime().seconds
        guard current.isFinite else { return }
        var target = max(0, current + delta)
        if let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0 {
            target = min(duration, target)
        }
        let targetTime = CMTime(seconds: target, preferredTimescale: 600)
        let wasPlaying = player.timeControlStatus == .playing
        player.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero)
        if wasPlaying {
            player.rate = selectedSpeed.rawValue
        }
    }

    func restartFromBeginning() {
        UserDefaults.standard.removeObject(forKey: resumeKey)
        resumedFromSeconds = nil
        seek(to: 0)
    }

    func selectSpeed(_ speed: PlaybackSpeed) {
        selectedSpeed = speed
        player.defaultRate = speed.rawValue
        if player.timeControlStatus == .playing {
            player.rate = speed.rawValue
        }
    }

    func toggleSubtitles() {
        subtitlesEnabled.toggle()
        updateActiveSubtitle()
    }

    func selectQuality(_ quality: StreamQuality) {
        selectedQuality = quality
        player.currentItem?.preferredPeakBitRate = quality.peakBitRate
    }

    func sendTelemetry() {
        telemetryStatus = "Gönderiliyor..."
        Task {
            do {
                try await telemetryService.send(videoId: videoId, metrics: metrics)
                telemetryStatus = "Sunucuya kaydedildi"
            } catch {
                telemetryStatus = "Gönderilemedi: \(error.localizedDescription)"
            }
        }
    }

    func formattedTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func savePlaybackPosition() {
        let current = player.currentTime().seconds
        guard current.isFinite else { return }

        if let duration = player.currentItem?.duration.seconds,
           duration.isFinite, duration > 0, current >= duration - 2.0 {
            UserDefaults.standard.removeObject(forKey: resumeKey)
            return
        }

        if current > 2.0 {
            UserDefaults.standard.set(current, forKey: resumeKey)
        }
    }

    private func updateActiveSubtitle() {
        guard subtitlesEnabled, !subtitles.isEmpty else {
            if activeSubtitleText != nil {
                activeSubtitleText = nil
            }
            return
        }

        let current = player.currentTime().seconds
        guard current.isFinite else { return }

        let matched = subtitles.first {
            current >= $0.startSeconds && current <= $0.endSeconds
        }?.text

        if activeSubtitleText != matched {
            activeSubtitleText = matched
        }
    }

    private func updateMetrics() {
        guard let event = player.currentItem?.accessLog()?.events.last else { return }
        metrics.startupTimeSeconds = max(0, event.startupTime)
        metrics.indicatedBitrateKbps = max(0, event.indicatedBitrate / 1000)
        metrics.observedBitrateKbps = max(0, event.observedBitrate / 1000)
        metrics.stallCount = event.numberOfStalls
    }
}
