import Foundation
import AVFoundation

struct Segment: Codable, Identifiable {
    var id = UUID()
    var start: Double
    var text: String
}
struct ActionItem: Codable, Identifiable {
    var id = UUID()
    var text: String
    var done = false
    var sourceTime: Double = 0
}
struct Call: Codable, Identifiable {
    var id = UUID()
    var title: String
    var date = Date()
    var duration: Double = 0
    var segments: [Segment] = []
    var summary = ""
    var tasks: [ActionItem] = []
    var status = "Запись сохранена"
    var folder: String { id.uuidString }
    var searchable: String { ([title, summary] + segments.map(\.text) + tasks.map(\.text)).joined(separator: " ") }
}
struct LocalFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

@MainActor final class Library: ObservableObject {
    @Published var calls: [Call] = []
    @Published var selection: UUID?
    @Published var query = ""
    @Published var busy = false
    @Published var recording = false
    @Published var phase = ""
    @Published var error: String?
    @Published var includeSystem = true
    @Published var elapsed = 0
    @Published var playing = false
    var timer: Timer?
    var player: AVAudioPlayer?
    let playbackEnd = PlaybackEnd()
    var recorder: RecordingSession?
    var runner = CloudRunner()
    var job: Task<Void, Never>?
    let root: URL
    init(rootOverride: URL? = nil) {
        root = rootOverride ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Aftercall", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let index = root.appendingPathComponent("library.json")
            if FileManager.default.fileExists(atPath: index.path) { calls = try JSONDecoder().decode([Call].self, from: Data(contentsOf: index)) }
        } catch { self.error = "Не удалось открыть библиотеку: \(error.localizedDescription). Файлы сохранены в \(root.path)." }
        selection = calls.first?.id
        playbackEnd.onFinish = { [weak self] in self?.playing = false }
    }
    var filtered: [Call] {
        calls.filter { query.isEmpty || $0.searchable.localizedStandardContains(query) }.sorted { $0.date > $1.date }
    }
    func folder(_ call: Call) -> URL { root.appendingPathComponent(call.folder, isDirectory: true) }
    func save() {
        do { try JSONEncoder().encode(calls).write(to: root.appendingPathComponent("library.json"), options: .atomic) }
        catch { self.error = "Не удалось сохранить библиотеку: \(error.localizedDescription)" }
    }
    func update(_ id: UUID, _ change: (inout Call) -> Void) {
        guard let i = calls.firstIndex(where: {$0.id == id}) else { return }
        change(&calls[i]); save()
    }
    func start() {
        guard !busy else { return }
        stopPlayback(); busy = true; phase = "Запрашиваю доступ к звуку…"
        job = Task {
            var call = Call(title: "Звонок \(Date().formatted(date: .abbreviated, time: .shortened))")
            call.status = "Идёт запись"
            let directory = folder(call)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let capture = CallRecorder()
                recorder = capture
                try await capture.start(in: directory, system: includeSystem)
                if Task.isCancelled { try? await capture.stop(); throw CancellationError() }
                calls.insert(call, at: 0); selection = call.id; save()
                recording = true; elapsed = 0; phase = "Идёт запись"
                timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [self] _ in
                    Task { @MainActor in self.elapsed += 1 }
                }
            } catch { self.error = error.localizedDescription; busy = false; recorder = nil }
        }
    }
    func stop(process: Bool = true) async {
        guard recording, let id = selection, let call = calls.first(where: {$0.id == id}) else { return }
        timer?.invalidate(); timer = nil; phase = "Сохраняю звук…"
        do {
            try await recorder?.stop(); recorder = nil; recording = false
            update(id) { $0.duration = Double(elapsed); $0.status = "Запись сохранена" }
            busy = false
            if process { analyze(call.id) }
        } catch { recording = false; busy = false; self.error = error.localizedDescription; update(id) {$0.status = "Звук требует проверки"} }
    }
    func analyze(_ id: UUID) {
        guard !busy, let call = calls.first(where: {$0.id == id}) else { return }
        busy = true; stopPlayback()
        job = Task {
            do {
                if try APIKeys.openRouter.read().isEmpty { throw LocalFailure(message: "Добавьте API-ключ OpenRouter в Настройках. Аудио сохранено на Mac.") }
                if call.segments.isEmpty, try APIKeys.groq.read().isEmpty { throw LocalFailure(message: "Добавьте API-ключ Groq в Настройках. Аудио сохранено на Mac.") }
                let directory = folder(call)
                var segments = call.segments
                if segments.isEmpty {
                    phase = "Подготавливаю аудио…"
                    let wav = directory.appendingPathComponent("audio.wav")
                    if !FileManager.default.fileExists(atPath: wav.path) {
                        try await AudioPreparation.makeWAV(in: directory)
                    }
                    try Task.checkCancellation()
                    let asset = AVURLAsset(url: wav)
                    if let duration = try? await asset.load(.duration), duration.seconds.isFinite {
                        update(id) {$0.duration = duration.seconds}
                    }
                    phase = "Сжимаю запись для хранения…"
                    try await AudioPreparation.archive(in: directory)
                    phase = "Распознаю речь через Groq…"
                    segments = try await runner.transcribe(wav: wav) { [self] message in
                        Task { @MainActor in self.phase = message }
                    }
                    update(id) { $0.segments = segments; $0.status = "Текст сохранён" }
                    try? FileManager.default.removeItem(at: directory.appendingPathComponent("groq-transcript.json"))
                    if FileManager.default.fileExists(atPath: directory.appendingPathComponent("recording.m4a").path) {
                        try? FileManager.default.removeItem(at: wav)
                    }
                }
                guard !segments.isEmpty else { throw LocalFailure(message: "Речь не найдена. Проверьте запись и разрешения на микрофон и системный звук.") }
                let result = try await runner.summarize(segments: segments) { [self] message in
                    Task { @MainActor in self.phase = message }
                }
                try Task.checkCancellation()
                update(id) { $0.summary = result.0; $0.tasks = result.1; $0.status = "Готово" }
            } catch {
                update(id) {$0.status = Task.isCancelled ? "Обработка остановлена" : "Не удалось обработать"}
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            busy = false; phase = ""
        }
    }
    func cancel() { job?.cancel() }
    func stopPlayback() { player?.stop(); player = nil; playing = false }
    func play(_ call: Call, at time: Double = 0) {
        stopPlayback()
        let candidates = ["recording.m4a", "audio.wav", "microphone.caf", "imported.m4a", "system.caf"]
        guard let url = candidates.map({folder(call).appendingPathComponent($0)}).first(where: {FileManager.default.fileExists(atPath: $0.path)}) else { return }
        do { player = try AVAudioPlayer(contentsOf: url); player?.delegate = playbackEnd; player?.currentTime = time; player?.play(); playing = true }
        catch { self.error = "Не удалось воспроизвести: \(error.localizedDescription)" }
    }
    func importAudio(_ url: URL) {
        guard !busy else { return }
        busy = true
        let call = Call(title: url.deletingPathExtension().lastPathComponent)
        let directory = folder(call)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: directory.appendingPathComponent("imported." + url.pathExtension.lowercased()))
            calls.insert(call, at: 0); selection = call.id; save(); busy = false; analyze(call.id)
        } catch { busy = false; self.error = error.localizedDescription }
    }
    func remove(_ call: Call) {
        guard !busy else { return }
        stopPlayback()
        do { try FileManager.default.removeItem(at: folder(call)); calls.removeAll {$0.id == call.id}; selection = calls.first?.id; save() }
        catch { self.error = "Не удалось удалить запись: \(error.localizedDescription)" }
    }
    func shutdown() async {
        cancel(); stopPlayback(); timer?.invalidate()
        await job?.value
        if recording { await stop(process: false) }
    }
}

final class PlaybackEnd: NSObject, AVAudioPlayerDelegate {
    var onFinish: (() -> Void)?
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { self.onFinish?() }
    }
}
