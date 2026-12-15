import Foundation
import AVFoundation

@main struct CoreTests {
    static func main() async {
        do {
            let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let input = URL(fileURLWithPath: CommandLine.arguments[2])
            try FileManager.default.copyItem(at: input, to: directory.appendingPathComponent("imported.wav"))
            try await AudioPreparation.makeWAV(in: directory)
            try await AudioPreparation.archive(in: directory)
            let runner = LocalRunner()
            let segments = try await runner.transcribe(wav: directory.appendingPathComponent("audio.wav"))
            guard segments.map(\.text).joined().lowercased().contains("country") else {throw LocalFailure(message: "Whisper did not recognize expected speech")}
            print("PASS: audio conversion, compression and timestamped transcription (\(segments.count) segments)")
            let result = try await runner.summarize(segments: [Segment(start: 0, text: "Антон: Макет главной страницы уже готов. Мария: Отлично. Тогда я отправлю его заказчику завтра до обеда. Антон: Договорились, запуск переносим на пятницу. Бюджет пока не согласован, нужно уточнить.")]) { print($0) }
            print("SUMMARY:\n\(result.0)\nTASKS: \(result.1.map(\.text))")
            let allTasks = result.1.map(\.text).joined(separator: " ").lowercased()
            guard !result.0.isEmpty, allTasks.contains("отправ"), allTasks.contains("завтра"), !result.1.contains(where: {$0.text.lowercased().contains("макет") && $0.text.lowercased().contains("готов")}) else { throw LocalFailure(message: "Future task extraction did not preserve the expected action and deadline") }
            print("PASS: Russian summary and task extraction")
            let encoded = try JSONEncoder().encode(Call(title: "Тест", segments: segments, summary: result.0, tasks: result.1))
            let decoded = try JSONDecoder().decode(Call.self, from: encoded)
            guard decoded.searchable.localizedStandardContains("макет") else {throw LocalFailure(message:"Persistence search mismatch")}
            try await MainActor.run {
                let root = directory.appendingPathComponent("library-test", isDirectory: true)
                let first = Library(rootOverride: root)
                first.calls = [decoded]; first.save()
                let reloaded = Library(rootOverride: root)
                reloaded.query = "МАКЕТ"
                guard reloaded.filtered.count == 1, reloaded.calls.first?.segments.first?.start == decoded.segments.first?.start else {throw LocalFailure(message: "Persistent library search failed")}
            }
            print("PASS: atomic library save/reload and Russian case-insensitive search")
            await runner.waitForExit()
            print("PASS: inference processes exited")
            let cancellation = Task {try await runner.transcribe(wav: directory.appendingPathComponent("audio.wav"))}
            try await Task.sleep(nanoseconds: 150_000_000)
            cancellation.cancel()
            runner.terminateAndWait()
            do { _ = try await cancellation.value; throw LocalFailure(message: "Cancellation unexpectedly succeeded") }
            catch is CancellationError {print("PASS: cancellation terminates child process")}
            await runner.waitForExit()
        } catch { fputs("FAIL: \(error.localizedDescription)\n", stderr); exit(1) }
    }
}
