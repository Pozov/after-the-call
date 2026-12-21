import Foundation
import AVFoundation

@main struct CoreTests {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
        buffer.frameLength = 44100
        for i in 0..<44100 { buffer.floatChannelData![0][i] = Float(sin(Double(i) * 440 * 2 * .pi / 44100)) * 0.1 }
        do { let file = try AVAudioFile(forWriting: directory.appendingPathComponent("imported.wav"), settings: format.settings); try file.write(from: buffer) }
        try await AudioPreparation.makeWAV(in: directory)
        let wav = try AVAudioFile(forReading: directory.appendingPathComponent("audio.wav"))
        precondition(wav.fileFormat.sampleRate == 16000 && wav.fileFormat.channelCount == 1)
        try await AudioPreparation.archive(in: directory)
        precondition(FileManager.default.fileExists(atPath: directory.appendingPathComponent("recording.m4a").path))
        let call = Call(title: "План", segments: [Segment(start: 3, text: "Макет готов")], summary: "Отправить завтра", tasks: [ActionItem(text: "Отправить макет")])
        await MainActor.run {
            let root = directory.appendingPathComponent("library")
            let library = Library(rootOverride: root); library.calls = [call]; library.save()
            let restored = Library(rootOverride: root); restored.query = "МАКЕТ"
            precondition(restored.filtered.count == 1 && restored.calls[0].segments[0].start == 3)
        }
        print("Audio conversion, archive, persistence and Russian search passed")
    }
}
