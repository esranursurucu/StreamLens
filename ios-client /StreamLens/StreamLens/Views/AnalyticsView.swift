import SwiftUI
import Charts

struct AnalyticsView: View {
    @AppStorage("serverBaseURL") private var serverBaseURL = "http://192.168.1.102:8000"

    @State private var records: [TelemetryRecord] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var avgStartup: Double {
        guard !records.isEmpty else { return 0 }
        return records.map(\.startupTimeSeconds).reduce(0, +) / Double(records.count)
    }

    private var avgBitrate: Double {
        guard !records.isEmpty else { return 0 }
        return records.map(\.indicatedBitrateKbps).reduce(0, +) / Double(records.count)
    }

    private var totalStalls: Int {
        records.map(\.stallCount).reduce(0, +)
    }

    private var recentRecords: [(index: Int, record: TelemetryRecord)] {
        Array(records.prefix(10).reversed().enumerated()).map { ($0.offset + 1, $0.element) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if isLoading && records.isEmpty {
                        ProgressView("QoE raporları yükleniyor...")
                            .tint(.accentColor)
                            .padding(.top, 50)
                    } else if let errorMessage {
                        VStack(spacing: 10) {
                            Image(systemName: "chart.bar.xaxis")
                                .font(.largeTitle)
                                .foregroundStyle(Color.accentColor)
                            Text("Veriler alınamadı")
                                .font(.headline)
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button("Tekrar Dene") {
                                Task { await loadTelemetry() }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.accentColor)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(24)
                        .background(Color(.systemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                    } else if records.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 38))
                                .foregroundStyle(Color.accentColor)
                            Text("Henüz QoE raporu yok")
                                .font(.headline)
                            Text("Bir videoyu oynatıp Teknik QoE panelinden 'Rapor Gönder' butonuna bastığında grafikler burada oluşacak.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(24)
                        .background(Color(.systemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                    } else {
                        summaryGrid
                        bitrateChartCard
                        startupChartCard
                        recentReportsList
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("QoE Analiz")
            .refreshable {
                await loadTelemetry()
            }
            .task {
                await loadTelemetry()
            }
        }
    }

    private var summaryGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            SummaryCard(title: "Toplam Rapor", value: "\(records.count)", icon: "doc.text.magnifyingglass")
            SummaryCard(title: "Ort. Açılış (TTFF)", value: String(format: "%.2f sn", avgStartup), icon: "timer")
            SummaryCard(title: "Ort. Kalite", value: String(format: "%.0f kbps", avgBitrate), icon: "sparkles.tv")
            SummaryCard(title: "Toplam Donma", value: "\(totalStalls)", icon: "checkmark.shield")
        }
    }

    private var bitrateChartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Seçilen Kalite Trendi (kbps)")
                .font(.subheadline.weight(.semibold))

            Chart(recentRecords, id: \.index) { item in
                BarMark(
                    x: .value("Ölçüm", "#\(item.index)"),
                    y: .value("Bitrate", item.record.indicatedBitrateKbps)
                )
                .foregroundStyle(Color.accentColor.gradient)
                .cornerRadius(6)
            }
            .frame(height: 170)
        }
        .padding(16)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var startupChartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Açılış Süresi — TTFF (sn)")
                .font(.subheadline.weight(.semibold))

            Chart(recentRecords, id: \.index) { item in
                LineMark(
                    x: .value("Ölçüm", "#\(item.index)"),
                    y: .value("TTFF", item.record.startupTimeSeconds)
                )
                .foregroundStyle(Color.accentColor)
                .lineStyle(StrokeStyle(lineWidth: 2.5))

                PointMark(
                    x: .value("Ölçüm", "#\(item.index)"),
                    y: .value("TTFF", item.record.startupTimeSeconds)
                )
                .foregroundStyle(Color.accentColor)
            }
            .frame(height: 150)
        }
        .padding(16)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var recentReportsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Son Ölçümler")
                .font(.headline)
                .padding(.horizontal, 4)

            ForEach(Array(records.prefix(15))) { record in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Video ID: \(record.videoId)")
                            .font(.subheadline.monospaced().weight(.semibold))
                        Text(String(format: "TTFF: %.2f sn • Ağ: %.0f kbps", record.startupTimeSeconds, record.observedBitrateKbps))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(String(format: "%.0f kbps", record.indicatedBitrateKbps))
                            .font(.caption.monospaced().weight(.bold))
                            .foregroundStyle(Color.accentColor)
                        Text(record.stallCount == 0 ? "Stabil" : "\(record.stallCount) donma")
                            .font(.caption2)
                            .foregroundStyle(record.stallCount == 0 ? Color.secondary : Color.orange)
                    }
                }
                .padding(12)
                .background(Color(.systemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    private func loadTelemetry() async {
        isLoading = true
        errorMessage = nil
        do {
            let service = TelemetryService(baseURL: serverBaseURL)
            records = try await service.fetchAll()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

private struct SummaryCard: View {
    let title: String
    let value: String
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title3.monospaced().weight(.bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}
