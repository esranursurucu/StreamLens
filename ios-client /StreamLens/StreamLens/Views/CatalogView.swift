import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct PickedVideo: Transferable, Sendable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let fileName = "StreamLens_\(Int(Date().timeIntervalSince1970)).\(ext)"
            let copyURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: copyURL.path) {
                try FileManager.default.removeItem(at: copyURL)
            }
            try FileManager.default.copyItem(at: received.file, to: copyURL)
            return Self(url: copyURL)
        }
    }
}

struct CatalogView: View {
    @AppStorage("serverBaseURL") private var serverBaseURL = "http://192.168.1.102:8000"

    @State private var videos: [VideoItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showSettings = false
    @State private var searchText = ""

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isPreparingVideo = false
    @State private var pendingUploadURL: URL?
    @State private var uploadTitleInput = ""
    @State private var showUploadSheet = false
    @State private var isUploading = false
    @State private var uploadBannerMessage: String?
    @State private var uploadFailed = false

    @State private var videoToRename: VideoItem?
    @State private var renameInput = ""
    @State private var showRenameAlert = false

    @State private var videoToDelete: VideoItem?
    @State private var showDeleteAlert = false

    private let videoService = VideoService()

    private var cleanedBaseURL: String {
        serverBaseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private var hasProcessingVideos: Bool {
        videos.contains { $0.isProcessing }
    }

    private var readyVideoCount: Int {
        videos.filter { $0.isReady }.count
    }

    private var processingVideoCount: Int {
        videos.filter { $0.isProcessing }.count
    }

    private var filteredVideos: [VideoItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return videos }
        return videos.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.videoId.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    heroCard
                    statusBanner
                    searchBar
                    libraryContent
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .refreshable {
                await loadVideos()
            }
            .navigationTitle("StreamLens")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    PhotosPicker(
                        selection: $selectedPhotoItem,
                        matching: .videos,
                        preferredItemEncoding: .current
                    ) {
                        Image(systemName: "plus")
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.accentColor)
                    }
                    .disabled(isUploading || isPreparingVideo)

                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    await prepareVideoForUpload(newItem)
                    selectedPhotoItem = nil
                }
            }
            .sheet(isPresented: $showUploadSheet, onDismiss: {
                if !isUploading, let url = pendingUploadURL {
                    try? FileManager.default.removeItem(at: url)
                    pendingUploadURL = nil
                }
            }) {
                uploadSheetView
            }
            .sheet(isPresented: $showSettings) {
                settingsSheetView
            }
            .alert("Başlığı Düzenle", isPresented: $showRenameAlert) {
                TextField("Yeni başlık", text: $renameInput)
                Button("İptal", role: .cancel) {
                    videoToRename = nil
                }
                Button("Kaydet") {
                    guard let video = videoToRename else { return }
                    let updatedTitle = renameInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    videoToRename = nil
                    guard !updatedTitle.isEmpty else { return }
                    Task { await performRename(video: video, newTitle: updatedTitle) }
                }
            }
            .alert("Videoyu Sil", isPresented: $showDeleteAlert) {
                Button("İptal", role: .cancel) {
                    videoToDelete = nil
                }
                Button("Sil", role: .destructive) {
                    guard let video = videoToDelete else { return }
                    videoToDelete = nil
                    Task { await performDelete(video: video) }
                }
            } message: {
                Text("\"\(videoToDelete?.title ?? "")\" yayını sunucudan ve kütüphaneden kalıcı olarak silinecek.")
            }
            .task {
                await loadVideos()
            }
            .task(id: hasProcessingVideos) {
                guard hasProcessingVideos else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    guard !Task.isCancelled else { break }
                    await refreshVideosSilently()
                }
            }
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        if isPreparingVideo {
            HStack(spacing: 12) {
                ProgressView()
                    .tint(.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Video galeriden hazırlanıyor...")
                        .font(.subheadline.weight(.semibold))
                    Text("Uzun veya iCloud'daki videolar birkaç saniye sürebilir.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(14)
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16))
        } else if isUploading {
            HStack(spacing: 12) {
                ProgressView()
                    .tint(.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Video sunucuya aktarılıyor...")
                        .font(.subheadline.weight(.semibold))
                    Text("Aktarım bitince dönüşüm arka planda devam edecek.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(14)
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16))
        } else if let uploadBannerMessage {
            HStack(spacing: 10) {
                Image(systemName: uploadFailed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(uploadFailed ? .orange : Color.accentColor)
                Text(uploadBannerMessage)
                    .font(.footnote.weight(.medium))
                Spacer()
                Button {
                    self.uploadBannerMessage = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    @ViewBuilder
    private var searchBar: some View {
        if !videos.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Color.accentColor)
                TextField("Kütüphanede video ara...", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    @ViewBuilder
    private var libraryContent: some View {
        if isLoading && videos.isEmpty {
            ProgressView("Videolar getiriliyor...")
                .tint(.accentColor)
                .padding(.top, 40)
        } else if let errorMessage {
            VStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 36))
                    .foregroundStyle(Color.accentColor)
                Text("Sunucuya bağlanılamadı")
                    .font(.headline)
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Tekrar Dene") {
                    Task { await loadVideos() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.accentColor)
            }
            .frame(maxWidth: .infinity)
            .padding(24)
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 18))
        } else if videos.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "film.stack")
                    .font(.system(size: 38))
                    .foregroundStyle(Color.accentColor)
                Text("Kütüphane henüz boş")
                    .font(.headline)
                Text("Yukarıdaki Galeriden Video Yükle butonuna basarak ilk ABR yayınını doğrudan telefonundan oluşturabilirsin.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(24)
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 18))
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Yayın Kütüphanesi")
                        .font(.headline)
                    Spacer()
                    Text("\(filteredVideos.count) video")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)

                if filteredVideos.isEmpty {
                    Text("Aramana uyan video bulunamadı.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 24)
                } else {
                    ForEach(filteredVideos) { video in
                        VideoCardRow(
                            video: video,
                            baseURL: cleanedBaseURL,
                            onRename: {
                                videoToRename = video
                                renameInput = video.title
                                showRenameAlert = true
                            },
                            onDelete: {
                                videoToDelete = video
                                showDeleteAlert = true
                            }
                        )
                    }
                }
            }
        }
    }

    private var uploadSheetView: some View {
        NavigationStack {
            VStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Yayın Başlığı")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)

                    TextField("Örn: Kanyon Drone Çekimi", text: $uploadTitleInput)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(Color(.secondarySystemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    Text("Video sunucuya aktarıldıktan sonra arka planda 360p/720p ABR'ye dönüştürülecek.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button {
                    guard let url = pendingUploadURL else { return }
                    let titleToSend = uploadTitleInput
                    pendingUploadURL = nil
                    showUploadSheet = false
                    Task {
                        await uploadPreparedVideo(fileURL: url, title: titleToSend)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up.circle.fill")
                        Text("Videoyu Yükle")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Color.accentColor)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }

                Spacer()
            }
            .padding(20)
            .navigationTitle("Yeni Yayın Ekle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("İptal") {
                        showUploadSheet = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var settingsSheetView: some View {
        NavigationStack {
            Form {
                Section("Backend Sunucu Adresi") {
                    TextField("http://192.168.x.x:8000", text: $serverBaseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    Text("Mac'inin Wi-Fi IP adresi değişirse buradan güncelleyip listeyi yenileyebilirsin.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Sunucu Ayarı")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        showSettings = false
                        Task { await loadVideos() }
                    }
                    .tint(.accentColor)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(errorMessage == nil ? Color.white : Color.yellow)
                        .frame(width: 8, height: 8)
                    Text(errorMessage == nil ? "Sunucu Bağlı" : "Bağlantı Bekleniyor")
                        .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.white.opacity(0.20))
                .clipShape(Capsule())

                Spacer()

                Image(systemName: "waveform.path.ecg")
                    .font(.title3.weight(.semibold))
                    .opacity(0.9)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Uçtan Uca Yayın Stüdyosu")
                    .font(.title3.weight(.bold))
                if processingVideoCount > 0 {
                    Text("\(readyVideoCount) hazır • \(processingVideoCount) arka planda işleniyor")
                        .font(.caption)
                        .opacity(0.95)
                } else {
                    Text("\(readyVideoCount) yayın hazır • Canlı QoE izleme aktif")
                        .font(.caption)
                        .opacity(0.9)
                }
            }

            PhotosPicker(
                selection: $selectedPhotoItem,
                matching: .videos,
                preferredItemEncoding: .current
            ) {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.fill")
                    Text(isPreparingVideo ? "Hazırlanıyor..." : (isUploading ? "Aktarılıyor..." : "Galeriden Video Yükle"))
                        .fontWeight(.semibold)
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(.white)
                .foregroundStyle(Color.accentColor)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(isUploading || isPreparingVideo)
        }
        .foregroundStyle(.white)
        .padding(18)
        .background(
            LinearGradient(
                colors: [
                    Color.accentColor,
                    Color(red: 0.0, green: 0.56, blue: 0.54)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .shadow(color: Color.accentColor.opacity(0.28), radius: 12, y: 6)
    }

    private func loadVideos() async {
        isLoading = true
        errorMessage = nil
        do {
            videos = try await videoService.fetchVideos(baseURL: cleanedBaseURL)
        } catch {
            errorMessage = "Adres: \(cleanedBaseURL)\n\(error.localizedDescription)"
        }
        isLoading = false
    }

    private func refreshVideosSilently() async {
        do {
            let latest = try await videoService.fetchVideos(baseURL: cleanedBaseURL)
            withAnimation(.easeInOut(duration: 0.2)) {
                videos = latest
            }
        } catch {
            // Sessiz yenilemede geçici ağ hatalarını görmezden gel
        }
    }

    private func prepareVideoForUpload(_ item: PhotosPickerItem) async {
        isPreparingVideo = true
        uploadBannerMessage = nil
        uploadFailed = false
        defer { isPreparingVideo = false }

        do {
            guard let picked = try await item.loadTransferable(type: PickedVideo.self) else {
                throw URLError(.cannotOpenFile)
            }
            pendingUploadURL = picked.url
            uploadTitleInput = ""
            showUploadSheet = true
        } catch {
            uploadFailed = true
            uploadBannerMessage = "Video seçilemedi: \(error.localizedDescription)"
        }
    }

    private func uploadPreparedVideo(fileURL: URL, title: String) async {
        isUploading = true
        uploadBannerMessage = nil
        uploadFailed = false
        defer { try? FileManager.default.removeItem(at: fileURL) }

        do {
            let uploaded = try await videoService.uploadVideo(
                baseURL: cleanedBaseURL,
                fileURL: fileURL,
                title: title
            )
            uploadBannerMessage = "Kuyruğa alındı, arka planda işleniyor: \(uploaded.title)"
            await loadVideos()
        } catch {
            uploadFailed = true
            uploadBannerMessage = "Yükleme başarısız: \(error.localizedDescription)"
        }

        isUploading = false
    }

    private func performRename(video: VideoItem, newTitle: String) async {
        uploadBannerMessage = nil
        uploadFailed = false
        do {
            _ = try await videoService.renameVideo(
                baseURL: cleanedBaseURL,
                videoId: video.videoId,
                newTitle: newTitle
            )
            uploadBannerMessage = "Başlık güncellendi: \(newTitle)"
            await loadVideos()
        } catch {
            uploadFailed = true
            uploadBannerMessage = "Başlık güncellenemedi: \(error.localizedDescription)"
        }
    }

    private func performDelete(video: VideoItem) async {
        uploadBannerMessage = nil
        uploadFailed = false
        do {
            try await videoService.deleteVideo(baseURL: cleanedBaseURL, videoId: video.videoId)
            uploadBannerMessage = "Yayın silindi: \(video.title)"
            await loadVideos()
        } catch {
            uploadFailed = true
            uploadBannerMessage = "Silinemedi: \(error.localizedDescription)"
        }
    }
}

private struct VideoCardRow: View {
    let video: VideoItem
    let baseURL: String
    let onRename: () -> Void
    let onDelete: () -> Void

    private var cleanTitle: String {
        video.title
            .replacingOccurrences(of: ".mov", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: ".mp4", with: "", options: .caseInsensitive)
    }

    private var thumbnailURL: URL? {
        guard let path = video.thumbnailPath else { return nil }
        return URL(string: "\(baseURL)\(path)")
    }

    var body: some View {
        HStack(spacing: 10) {
            if video.isReady {
                NavigationLink {
                    PlayerView(baseURL: baseURL, video: video)
                } label: {
                    cardContent
                }
                .buttonStyle(.plain)
            } else {
                cardContent
            }

            Menu {
                Button {
                    onRename()
                } label: {
                    Label("Adını Değiştir", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Label("Sil", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
        }
        .padding(12)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
    }

    private var cardContent: some View {
        HStack(spacing: 14) {
            ZStack {
                if let thumbnailURL {
                    AsyncImage(url: thumbnailURL) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                        default:
                            fallbackThumbnail
                        }
                    }
                } else {
                    fallbackThumbnail
                }

                if video.isProcessing {
                    Color.black.opacity(0.45)
                    ProgressView()
                        .tint(.white)
                } else if video.isFailed {
                    Color.black.opacity(0.5)
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                } else {
                    Circle()
                        .fill(.black.opacity(0.45))
                        .frame(width: 28, height: 28)
                    Image(systemName: "play.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 88, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 6) {
                Text(cleanTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    statusBadge

                    Text("ID: \(video.videoId)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }

                if video.isFailed, let errorMessage = video.errorMessage, !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var statusBadge: some View {
        if video.isProcessing {
            Text("İşleniyor...")
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.orange.opacity(0.18))
                .foregroundStyle(.orange)
                .clipShape(Capsule())
        } else if video.isFailed {
            Text("Hata")
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.red.opacity(0.16))
                .foregroundStyle(.red)
                .clipShape(Capsule())
        } else {
            Text(video.isABR ? "ABR" : "HLS")
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.15))
                .foregroundStyle(Color.accentColor)
                .clipShape(Capsule())
        }
    }

    private var fallbackThumbnail: some View {
        LinearGradient(
            colors: [
                Color.accentColor.opacity(0.24),
                Color.accentColor.opacity(0.08)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
