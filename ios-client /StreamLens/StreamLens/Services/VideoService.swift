import Foundation

struct VideoService {
    func fetchVideos(baseURL: String) async throws -> [VideoItem] {
        let cleaned = clean(baseURL)
        guard let url = URL(string: "\(cleaned)/api/videos") else {
            throw URLError(.badURL)
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode([VideoItem].self, from: data)
    }

    func fetchChapters(baseURL: String, videoId: String) async throws -> [VideoChapter] {
        let cleaned = clean(baseURL)
        guard let url = URL(string: "\(cleaned)/api/videos/\(videoId)/chapters") else {
            throw URLError(.badURL)
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode([VideoChapter].self, from: data)
    }

    func fetchSubtitles(baseURL: String, videoId: String) async throws -> [SubtitleCue] {
        let cleaned = clean(baseURL)
        guard let url = URL(string: "\(cleaned)/api/videos/\(videoId)/subtitles") else {
            throw URLError(.badURL)
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode([SubtitleCue].self, from: data)
    }

    func transcribeVideo(baseURL: String, videoId: String) async throws -> [VideoChapter] {
        let cleaned = clean(baseURL)
        guard let url = URL(string: "\(cleaned)/api/videos/\(videoId)/transcribe") else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 300

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode([VideoChapter].self, from: data)
    }

    func uploadVideo(baseURL: String, fileURL: URL, title: String? = nil) async throws -> VideoItem {
        let cleaned = clean(baseURL)
        guard let url = URL(string: "\(cleaned)/api/videos/upload") else {
            throw URLError(.badURL)
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        let multipartURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("upload_\(UUID().uuidString).multipart")

        FileManager.default.createFile(atPath: multipartURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: multipartURL) }

        let filename = fileURL.lastPathComponent
        let ext = fileURL.pathExtension.lowercased()
        let mimeType = (ext == "mp4") ? "video/mp4" : "video/quicktime"

        do {
            let outputHandle = try FileHandle(forWritingTo: multipartURL)
            defer { try? outputHandle.close() }

            if let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedTitle.isEmpty {
                try outputHandle.write(contentsOf: Data("--\(boundary)\r\n".utf8))
                try outputHandle.write(contentsOf: Data("Content-Disposition: form-data; name=\"title\"\r\n\r\n".utf8))
                try outputHandle.write(contentsOf: Data("\(trimmedTitle)\r\n".utf8))
            }

            try outputHandle.write(contentsOf: Data("--\(boundary)\r\n".utf8))
            try outputHandle.write(contentsOf: Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".utf8))
            try outputHandle.write(contentsOf: Data("Content-Type: \(mimeType)\r\n\r\n".utf8))

            let inputHandle = try FileHandle(forReadingFrom: fileURL)
            defer { try? inputHandle.close() }

            let chunkSize = 1_048_576
            while let chunk = try inputHandle.read(upToCount: chunkSize), !chunk.isEmpty {
                try outputHandle.write(contentsOf: chunk)
            }

            try outputHandle.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await URLSession.shared.upload(for: request, fromFile: multipartURL)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(VideoItem.self, from: data)
    }

    func renameVideo(baseURL: String, videoId: String, newTitle: String) async throws -> VideoItem {
        let cleaned = clean(baseURL)
        guard let url = URL(string: "\(cleaned)/api/videos/\(videoId)") else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["title": newTitle])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(VideoItem.self, from: data)
    }

    func deleteVideo(baseURL: String, videoId: String) async throws {
        let cleaned = clean(baseURL)
        guard let url = URL(string: "\(cleaned)/api/videos/\(videoId)") else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    private func clean(_ baseURL: String) -> String {
        baseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}
