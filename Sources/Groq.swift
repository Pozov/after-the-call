import Foundation
import AVFoundation

struct GroqClient {
    var session: URLSession = .shared
    func transcribe(audio: Data, key: String) async throws -> [Segment] {
        try Task.checkCancellation()
        guard !key.isEmpty else { throw LocalFailure(message: "Добавьте API-ключ Groq в Настройках. Аудио сохранено на Mac.") }
        guard audio.count < 25_000_000 else { throw LocalFailure(message: "Аудиофрагмент превышает лимит Groq 25 МБ.") }
        let boundary = "AfterTheCall-" + UUID().uuidString
        var body = Data()
        func append(_ value: String) { body.append(Data(value.utf8)) }
        for (name, value) in [("model", "whisper-large-v3-turbo"), ("response_format", "verbose_json"), ("timestamp_granularities[]", "segment"), ("temperature", "0")] {
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n")
        body.append(audio); append("\r\n--\(boundary)--\r\n")
        var request = URLRequest(url: URL(string: "https://api.groq.com/openai/v1/audio/transcriptions")!)
        request.httpMethod = "POST"; request.timeoutInterval = 180
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw LocalFailure(message: "Groq не ответил. Аудио сохранено на Mac.") }
        guard (200..<300).contains(http.statusCode) else {
            let message: String
            switch http.statusCode {
            case 401, 403: message = "Проверьте API-ключ Groq и разрешение на Whisper."
            case 429: message = "Достигнут бесплатный лимит Groq. Повторите обработку позже — готовые фрагменты сохранены."
            case 402: message = "Groq отклонил запрос. Проверьте доступ к бесплатному тарифу."
            case 413: message = "Groq отклонил слишком большой аудиофрагмент."
            default: message = "Groq сейчас недоступен (код \(http.statusCode)). Повторите позже."
            }
            throw LocalFailure(message: message + " Аудио сохранено на Mac.")
        }
        struct Reply: Decodable {
            struct Entry: Decodable { let start: Double; let text: String }
            let text: String
            let segments: [Entry]?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw LocalFailure(message: "Groq вернул неверный формат ответа. Аудио сохранено.") }
        if let entries = reply.segments, !entries.isEmpty {
            guard entries.allSatisfy({ $0.start.isFinite && $0.start >= 0 }) else { throw LocalFailure(message: "Groq вернул неверные временные метки. Аудио сохранено.") }
            return entries.compactMap {
                let text = $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : Segment(start: $0.start, text: text)
            }
        }
        let text = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? [] : [Segment(start: 0, text: text)]
    }
}

extension CloudRunner {
    // WAV is generated at 16 kHz, mono, Int16. Five minutes are under 10 MB.
    // Save completed chunks so a quota failure does not consume quota again on retry.
    private struct Checkpoint: Codable {
        var frameCount: Int64
        var sampleRate: Double
        var nextFrame: Int64 = 0
        var segments: [Segment] = []
    }
    func transcribe(wav: URL, key suppliedKey: String? = nil, progress: @escaping @Sendable (String) -> Void = { _ in }) async throws -> [Segment] {
        let key = try suppliedKey ?? APIKeys.groq.read()
        guard !key.isEmpty else { throw LocalFailure(message: "Добавьте API-ключ Groq в Настройках. Аудио сохранено.") }
        let file = try AVAudioFile(forReading: wav, commonFormat: .pcmFormatInt16, interleaved: true)
        let format = file.processingFormat
        guard format.sampleRate == 16000, format.channelCount == 1 else { throw LocalFailure(message: "Подготовленное аудио должно быть 16 кГц, моно.") }
        let chunkFrames = AVAudioFrameCount(format.sampleRate * 300)
        let checkpointURL = wav.deletingLastPathComponent().appendingPathComponent("groq-transcript.json")
        var checkpoint = Checkpoint(frameCount: file.length, sampleRate: format.sampleRate)
        if let data = try? Data(contentsOf: checkpointURL), let saved = try? JSONDecoder().decode(Checkpoint.self, from: data),
           saved.frameCount == file.length, saved.sampleRate == format.sampleRate, saved.nextFrame >= 0, saved.nextFrame <= file.length {
            checkpoint = saved
        }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("aftercall-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temporary) }
        while checkpoint.nextFrame < file.length {
            try Task.checkCancellation()
            let offset = checkpoint.nextFrame
            let count = AVAudioFrameCount(min(Int64(chunkFrames), file.length - offset))
            progress("Groq: распознано \(timeLabel(Double(offset) / format.sampleRate)) из \(timeLabel(Double(file.length) / format.sampleRate))…")
            file.framePosition = offset
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { throw LocalFailure(message: "Не хватает памяти для аудиофрагмента.") }
            try file.read(into: buffer, frameCount: count)
            guard buffer.frameLength > 0 else { throw LocalFailure(message: "Не удалось прочитать аудиофрагмент.") }
            let chunk = temporary.appendingPathComponent("chunk.wav")
            try? FileManager.default.removeItem(at: chunk)
            do {
                let writer = try AVAudioFile(forWriting: chunk, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
                try writer.write(from: buffer)
            }
            let entries = try await GroqClient(session: session).transcribe(audio: Data(contentsOf: chunk), key: key)
            checkpoint.segments += entries.map { Segment(start: Double(offset) / format.sampleRate + $0.start, text: $0.text) }
            checkpoint.nextFrame = offset + Int64(buffer.frameLength)
            try JSONEncoder().encode(checkpoint).write(to: checkpointURL, options: .atomic)
        }
        // Keep the checkpoint until the Library has saved the final transcript.
        return checkpoint.segments
    }
}
