import SwiftUI
import AVKit

struct PlayerView: View {
    let videoTitle: String
    @StateObject private var viewModel: PlayerViewModel

    @State private var showQoEPanel = false
    @State private var searchText = ""

    @MainActor
    init(baseURL: String, video: VideoItem) {
        self.videoTitle = video.title
        _viewModel = StateObject(
            wrappedValue: PlayerViewModel(baseURL: baseURL, video: video)
        )
    }

    private var filteredChapters: [VideoChapter] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return viewModel.chapters }
        return viewModel.chapters.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.summary.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                videoPlayerSection
                resumedBanner
                playbackControlBar

                if viewModel.isABR {
                    qualitySelector
                }

                qoePanel
                chaptersSection
            }
            .padding()
        }
        .navigationTitle(videoTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.loadMediaMetadata()
        }
    }

    private var videoPlayerSection: some View {
        ZStack(alignment: .bottom) {
            VideoPlayer(player: viewModel.player)
                .frame(height: 230)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .shadow(color: Color.black.opacity(0.08), radius: 8, y: 4)
                .onAppear {
                    viewModel.startPlaybackAndMonitoring()
                }
                .onDisappear {
                    viewModel.pauseAndSavePosition()
                }

            if viewModel.subtitlesEnabled, let subtitleText = viewModel.activeSubtitleText {
                Text(subtitleText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 14)
                    .padding(.bottom, 42)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var resumedBanner: some View {
        if let resumed = viewModel.resumedFromSeconds {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(Color.accentColor)
                Text("Kaldığın yerden devam edildi (\(viewModel.formattedTime(resumed)))")
                    .font(.caption.weight(.medium))
                Spacer()
                Button("Baştan Başla") {
                    viewModel.restartFromBeginning()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    private var playbackControlBar: some View {
        HStack(spacing: 10) {
            Button {
                viewModel.skip(by: -10)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "gobackward.10")
                    Text("10 sn")
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(Color(.systemBackground))
                .foregroundStyle(Color.primary)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            Button {
                viewModel.skip(by: 10)
            } label: {
                HStack(spacing: 4) {
                    Text("10 sn")
                    Image(systemName: "goforward.10")
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(Color(.systemBackground))
                .foregroundStyle(Color.primary)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            Spacer()

            Menu {
                ForEach(PlaybackSpeed.allCases) { speed in
                    Button {
                        viewModel.selectSpeed(speed)
                    } label: {
                        HStack {
                            Text(speed.label)
                            if viewModel.selectedSpeed == speed {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "gauge.with.needle")
                    Text(viewModel.selectedSpeed.label)
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(viewModel.selectedSpeed == .x1 ? Color(.systemBackground) : Color.accentColor)
                .foregroundStyle(viewModel.selectedSpeed == .x1 ? Color.primary : Color.white)
                .clipShape(Capsule())
            }

            Button {
                viewModel.toggleSubtitles()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: viewModel.subtitlesEnabled ? "captions.bubble.fill" : "captions.bubble")
                    Text("CC")
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(
                    viewModel.subtitlesEnabled && !viewModel.subtitles.isEmpty
                        ? Color.accentColor
                        : Color(.systemBackground)
                )
                .foregroundStyle(
                    viewModel.subtitlesEnabled && !viewModel.subtitles.isEmpty
                        ? Color.white
                        : Color.secondary
                )
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(viewModel.subtitles.isEmpty)
        }
        .padding(10)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var qualitySelector: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "sparkles.tv")
                    .foregroundStyle(Color.accentColor)
                Text("Kalite (ABR)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.secondary)
            }

            Spacer()

            ForEach(StreamQuality.allCases) { quality in
                Button {
                    viewModel.selectQuality(quality)
                } label: {
                    Text(quality.rawValue)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            viewModel.selectedQuality == quality
                                ? Color.accentColor
                                : Color(.systemBackground)
                        )
                        .foregroundStyle(
                            viewModel.selectedQuality == quality
                                ? Color.white
                                : Color.primary
                        )
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var qoePanel: some View {
        VStack(spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showQoEPanel.toggle()
                }
            } label: {
                HStack {
                    Image(systemName: "waveform.path.ecg")
                        .foregroundStyle(Color.accentColor)
                    Text("Teknik QoE İstatistikleri")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.primary)
                    Spacer()
                    Text(viewModel.metrics.stallCount == 0 ? "Stabil" : "\(viewModel.metrics.stallCount) donma")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.15))
                        .foregroundStyle(Color.accentColor)
                        .clipShape(Capsule())
                    Image(systemName: showQoEPanel ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.secondary)
                }
            }
            .buttonStyle(.plain)

            if showQoEPanel {
                LazyVGrid(
                    columns: [GridItem(.flexible()), GridItem(.flexible())],
                    spacing: 10
                ) {
                    MetricCard(
                        title: "Açılış (TTFF)",
                        value: String(format: "%.2f sn", viewModel.metrics.startupTimeSeconds),
                        icon: "timer"
                    )
                    MetricCard(
                        title: "Seçilen Kalite",
                        value: String(format: "%.0f kbps", viewModel.metrics.indicatedBitrateKbps),
                        icon: "sparkles.tv"
                    )
                    MetricCard(
                        title: "Ağ Hızı",
                        value: String(format: "%.0f kbps", viewModel.metrics.observedBitrateKbps),
                        icon: "speedometer"
                    )
                    MetricCard(
                        title: "Donma (Stall)",
                        value: "\(viewModel.metrics.stallCount)",
                        icon: "checkmark.shield"
                    )
                }

                HStack {
                    Text(viewModel.telemetryStatus)
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                    Spacer()
                    Button("Rapor Gönder") {
                        viewModel.sendTelemetry()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .tint(.accentColor)
                }
                .padding(.top, 4)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var chaptersSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Sahneye Atla")
                    .font(.headline)
                Spacer()
                if viewModel.isTranscribing {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.accentColor)
                        Text("Analiz ediliyor...")
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                    }
                } else if !viewModel.chapters.isEmpty {
                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.caption2)
                            Text("Whisper AI")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.15))
                        .foregroundStyle(Color.accentColor)
                        .clipShape(Capsule())

                        Button {
                            Task { await viewModel.generateChapters() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if viewModel.isLoadingChapters {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(.accentColor)
                    Text("Bölümler yükleniyor...")
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
                .padding(.vertical, 12)
            } else if viewModel.chapters.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "waveform.badge.magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                    Text("Henüz ses analizi yapılmadı")
                        .font(.subheadline.weight(.semibold))
                    Text(viewModel.chapterErrorMessage ?? "Whisper ile videodaki konuşmaları zaman damgalı bölümlere ve canlı altyazıya dönüştürebilirsin.")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                    Button {
                        Task { await viewModel.generateChapters() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                            Text(viewModel.isTranscribing ? "Analiz Ediliyor..." : "Whisper ile Analiz Et")
                                .fontWeight(.semibold)
                        }
                        .font(.caption)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.accentColor)
                    .disabled(viewModel.isTranscribing)
                }
                .frame(maxWidth: .infinity)
                .padding(18)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 14))
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Color.accentColor)
                    TextField("Konuşma içinde kelime ara...", text: $searchText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
                .padding(10)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12))

                if filteredChapters.isEmpty {
                    Text("Aramana uyan konuşma bölümü bulunamadı.")
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                        .padding(.vertical, 8)
                } else {
                    VStack(spacing: 8) {
                        ForEach(filteredChapters) { chapter in
                            Button {
                                viewModel.seek(to: chapter.timestampSeconds)
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Text(chapter.formattedTime)
                                        .font(.caption.monospaced().weight(.bold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(Color.accentColor.opacity(0.15))
                                        .foregroundStyle(Color.accentColor)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(chapter.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(Color.primary)
                                            .multilineTextAlignment(.leading)
                                        Text(chapter.summary)
                                            .font(.caption)
                                            .foregroundStyle(Color.secondary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }

                                    Spacer(minLength: 4)

                                    Image(systemName: "arrow.up.forward.circle")
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.top, 2)
                                }
                                .padding(12)
                                .background(Color(.secondarySystemBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

private struct MetricCard: View {
    let title: String
    let value: String
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
            Text(value)
                .font(.subheadline.monospaced().weight(.bold))
                .foregroundStyle(Color.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
