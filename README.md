# StreamLens

StreamLens, uçtan uca çalışan yerel bir OTT video yayın, adaptif akış (ABR), yapay zeka destekli ses analizi ve canlı QoE (Quality of Experience) telemetri platformudur.

Proje; büyük video dosyalarını mobil cihazdan sunucuya aktaran, arka planda çoklu çözünürlükte HLS akışına dönüştüren, Türkçe konuşmaları otomatik olarak zaman damgalı bölümlere ve WebVTT altyazılarına ayıran bir **FastAPI** backend servisi ile **SwiftUI** tabanlı native bir **iOS** uygulamasından oluşur.

---

## Temel Özellikler

### Yayın ve Medya İşleme (Backend)
* **Çoklu Kalite Adaptif Akış (ABR HLS):** Yüklenen videolar FFmpeg ile `360p (800 kbps)` ve `720p (2800 kbps)` katmanlarına ayrılır ve `master.m3u8` üzerinden servis edilir.
* **Asenkron Arka Plan Kuyruğu:** Video aktarımı tamamlandığı anda kapak görseli üretilir ve istemci bekletilmeden dönüşüm süreci FastAPI `BackgroundTasks` üzerinden yürütülür (`processing` / `ready` / `failed` durum takibi).
* **Yerel Whisper AI Ses Analizi:** `faster-whisper` (`small` model, Türkçe dil yapılandırması) ile videodaki konuşmalar zaman damgalı sahne bölümlerine dönüştürülür ve standart `.vtt` (WebVTT) altyazı dosyası üretilir.
* **Kalıcı Veri Yönetimi:** Video kataloğu, işleme durumları, bölüm kayıtları ve QoE telemetri ölçümleri SQLite (`streamlens.db`) veritabanında saklanır.

### iOS İstemci Uygulaması (SwiftUI)
* **Kütüphane Yönetimi:** Galeriden büyük boyutlu video seçme (disk tabanlı parçalı multipart yükleme), özel başlık belirleme, arama, yeniden adlandırma, silme ve canlı işleme durumu yenileme.
* **Gelişmiş Oynatıcı Deneyimi:** `AVPlayer` tabanlı canlı kalite seçici (`Oto / 720p / 360p`), açılıp kapanabilen senkronize canlı altyazı (`CC`), ±10 saniye sarma, oynatma hızı (`0.75x – 2x`) ve kaldığın yerden devam etme.
* **Sahneye Atla (İçerik İçi Arama):** Whisper tarafından çıkarılan konuşma metinleri içinde kelime arayıp ilgili saniyeye doğrudan geçiş yapma ve mevcut videoları telefon üzerinden yeniden analiz etme.
* **Canlı QoE Telemetri ve Analiz Ekranı:** `AVPlayerItemAccessLog` üzerinden TTFF (açılış süresi), seçilen bitrate, gözlemlenen ağ hızı ve donma (stall) verilerinin canlı izlenmesi, sunucuya raporlanması ve **Swift Charts** ile grafikleştirilmesi.

---

## Sistem Mimarisi

```text
+-----------------------------------+          HTTP / REST + HLS           +------------------------------------------+
|         iOS Uygulaması            | <----------------------------------> |           FastAPI Backend                |
|         (SwiftUI / AVKit)         |                                      |         (Python / Uvicorn)               |
+-----------------------------------+                                      +------------------------------------------+
| - Katalog & Video Yükleme         |   POST /api/videos/upload            | - BackgroundTasks Asenkron Kuyruk        |
| - ABR Oynatıcı & Canlı CC         |   GET  /hls/{id}/master.m3u8         | - FFmpeg (360p/720p ABR + Thumbnail)     |
| - Whisper Bölüm Arama             |   GET  /api/videos/{id}/chapters     | - faster-whisper (small / TR + WebVTT)   |
| - Swift Charts QoE Analiz         |   POST /api/telemetry                | - SQLite (videos, chapters, telemetry)   |
+-----------------------------------+                                      +------------------------------------------+
```

---

## Teknoloji Yığını

| Katman | Kullanılan Teknolojiler |
| :--- | :--- |
| **iOS İstemci** | Swift, SwiftUI, AVKit, AVFoundation, Swift Charts, PhotosUI |
| **Backend API** | Python 3, FastAPI, Uvicorn, Pydantic |
| **Medya & Akış** | FFmpeg, FFprobe, HLS (ABR `master.m3u8`), WebVTT (`.vtt`) |
| **Yapay Zeka** | `faster-whisper` (`small`, CPU `int8`), NumPy, Python `wave` |
| **Veritabanı** | SQLite (`streamlens.db`) |

---

## API Uç Noktaları

| Metot | Uç Nokta | Açıklama |
| :--- | :--- | :--- |
| `GET` | `/` | Sunucu sağlık kontrolü |
| `GET` | `/api/videos` | Tüm videoları ve işleme durumlarını listeler |
| `POST` | `/api/videos/upload` | Videoyu alır, kapak üretir ve arka plan ABR + Whisper kuyruğuna ekler |
| `PATCH` | `/api/videos/{video_id}` | Video başlığını günceller |
| `DELETE` | `/api/videos/{video_id}` | Videoyu, HLS segmentlerini, kapağını, altyazısını ve kayıtlarını siler |
| `GET` | `/api/videos/{video_id}/chapters` | Videoya ait zaman damgalı konuşma bölümlerini döndürür |
| `GET` | `/api/videos/{video_id}/subtitles` | WebVTT dosyasından cümle bazlı altyazı satırlarını JSON olarak döndürür |
| `POST` | `/api/videos/{video_id}/transcribe` | Mevcut video için Whisper analizini ve `.vtt` üretimini tetikler |
| `POST` | `/api/telemetry` | Oynatıcıdan gelen QoE ölçüm raporunu kaydeder |
| `GET` | `/api/telemetry` | Kayıtlı QoE telemetri geçmişini listeler |

---

## Ekran Görüntüleri

| Yayın Kütüphanesi | ABR Oynatıcı & Canlı Altyazı | QoE Analiz (Swift Charts) |
| :---: | :---: | :---: |
| ![Kütüphane](docs/screenshots/catalog.png) | ![Oynatıcı](docs/screenshots/player.png) | ![QoE Analiz](docs/screenshots/analytics.png) |

---

## Kurulum ve Çalıştırma

### Ön Koşullar
* macOS ve Xcode (iOS 17+)
* Python 3.10+
* FFmpeg (`brew install ffmpeg`)

### 1. Backend Kurulumu

```bash
cd backend
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```

Sunucu ayağa kalktığında interaktif API dokümantasyonuna `http://127.0.0.1:8000/docs` adresinden erişebilirsiniz.

### 2. iOS Uygulaması Kurulumu

1. Xcode ile `ios-client/StreamLens/StreamLens.xcodeproj` projesini açın ve hedef cihazınızı seçip derleyin (`Cmd + R`).
2. Aynı Wi-Fi ağında olmak koşuluyla, uygulama içindeki **Sunucu Ayarı** ekranından Mac'inizin yerel IP adresini girin (ör. `http://192.168.1.25:8000`).
3. **Galeriden Video Yükle** butonundan bir video yükleyip ABR dönüşümünü, Whisper bölüm/altyazı üretimini ve QoE analiz ekranını test edebilirsiniz.