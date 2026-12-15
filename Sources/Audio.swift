import Foundation
import AVFoundation
import ScreenCaptureKit
import CoreMedia

final class SystemAudioSink: NSObject, SCStreamOutput, SCStreamDelegate {
    private var file: AVAudioFile?
    private let url: URL
    private(set) var failure: Error?
    init(url: URL) { self.url = url }
    func stream(_ stream: SCStream, didStopWithError error: Error) { failure = error }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sample.isValid, failure == nil,
              let description = sample.formatDescription else { return }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let count = AVAudioFrameCount(sample.numSamples)
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return }
        buffer.frameLength = count
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList)
        guard status == noErr else { failure = LocalFailure(message: "Не удалось прочитать системный звук (\(status))."); return }
        do {
            if file == nil { file = try AVAudioFile(forWriting: url, settings: format.settings) }
            try file?.write(from: buffer)
        } catch { failure = error }
    }
    func close() { file = nil }
}

@MainActor protocol RecordingSession: AnyObject {
    func stop() async throws
}

@MainActor final class CallRecorder: RecordingSession {
    private var microphone: AVAudioRecorder?
    private var stream: SCStream?
    private var sink: SystemAudioSink?
    private let queue = DispatchQueue(label: "aftercall.system-audio")
    func start(in directory: URL, system: Bool) async throws {
        let allowed = await AVCaptureDevice.requestAccess(for: .audio)
        guard allowed else { throw LocalFailure(message: "Разрешите микрофон: Системные настройки → Конфиденциальность и безопасность → Микрофон → After The Call.") }
        if system {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard let display = content.displays.first else { throw LocalFailure(message: "Экран для захвата звука не найден.") }
                let config = SCStreamConfiguration()
                config.capturesAudio = true; config.excludesCurrentProcessAudio = true
                config.sampleRate = 48000; config.channelCount = 2
                config.width = 2; config.height = 2
                config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
                config.queueDepth = 3
                let sink = SystemAudioSink(url: directory.appendingPathComponent("system.caf"))
                let capture = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: config, delegate: sink)
                try capture.addStreamOutput(sink, type: .audio, sampleHandlerQueue: queue)
                self.sink = sink; stream = capture
                try await capture.startCapture()
            } catch {
                try? await stream?.stopCapture(); stream = nil; sink = nil
                throw LocalFailure(message: "Не удалось начать запись звука звонка. Разрешите запись экрана для «After The Call» в Системных настройках → Конфиденциальность и безопасность и перезапустите приложение. Для проверки можно выключить «Звук собеседников». Подробности: \(error.localizedDescription)")
            }
        }
        do {
            let recorder = try AVAudioRecorder(url: directory.appendingPathComponent("microphone.caf"), settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000.0,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
            ])
            microphone = recorder
            guard recorder.record() else { throw LocalFailure(message: "Микрофон не начал запись. Проверьте выбранный вход в настройках звука.") }
        } catch { try? await stream?.stopCapture(); stream = nil; sink = nil; throw error }
    }
    func stop() async throws {
        microphone?.stop(); microphone = nil
        var stopError: Error?
        do { try await stream?.stopCapture() } catch { stopError = error }
        stream = nil
        await withCheckedContinuation { continuation in queue.async { continuation.resume() } }
        let audioError = sink?.failure
        sink?.close(); sink = nil
        if let error = audioError ?? stopError { throw LocalFailure(message: "Запись остановлена с ошибкой. Исходные файлы сохранены. \(error.localizedDescription)") }
    }
}

enum AudioPreparation {
    static func archive(in directory: URL) async throws {
        let final = directory.appendingPathComponent("recording.m4a")
        if FileManager.default.fileExists(atPath: final.path) { return }
        let asset = AVURLAsset(url: directory.appendingPathComponent("audio.wav"))
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { return }
        let temp = directory.appendingPathComponent("archiving.m4a")
        try? FileManager.default.removeItem(at: temp)
        exporter.outputURL = temp; exporter.outputFileType = .m4a
        await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                exporter.exportAsynchronously { continuation.resume() }
            }
        }, onCancel: { exporter.cancelExport() })
        try Task.checkCancellation()
        guard exporter.status == .completed else {
            throw exporter.error ?? LocalFailure(message: "Не удалось сжать запись. Исходное аудио сохранено.")
        }
        try FileManager.default.moveItem(at: temp, to: final)
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            if url.lastPathComponent == "microphone.caf" || url.lastPathComponent == "system.caf" || url.lastPathComponent.hasPrefix("imported.") {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    static func makeWAV(in directory: URL) async throws {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let input = files.filter {$0.lastPathComponent == "recording.m4a" || $0.lastPathComponent == "microphone.caf" || $0.lastPathComponent == "system.caf" || $0.lastPathComponent.hasPrefix("imported.")}
        guard !input.isEmpty else { throw LocalFailure(message: "В папке звонка нет аудио.") }
        let composition = AVMutableComposition()
        var longest = CMTime.zero
        for url in input {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard let source = tracks.first else { continue }
            let duration = try await asset.load(.duration)
            guard duration.isNumeric, duration.seconds > 0 else { continue }
            guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: source, at: .zero)
            longest = CMTimeMaximum(longest, duration)
        }
        guard longest.seconds > 0 else { throw LocalFailure(message: "Аудиозапись пустая.") }
        let tracks = composition.tracks(withMediaType: .audio)
        let mix = AVMutableAudioMix()
        mix.inputParameters = tracks.map { track in
            let parameter = AVMutableAudioMixInputParameters(track: track)
            parameter.setVolume(tracks.count > 1 ? 0.5 : 1, at: .zero)
            return parameter
        }
        let reader = try AVAssetReader(asset: composition)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16000.0, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: settings)
        output.audioMix = mix
        reader.add(output)
        let temp = directory.appendingPathComponent("preparing.wav")
        try? FileManager.default.removeItem(at: temp)
        let format = AVAudioFormat(settings: settings)!
        var file: AVAudioFile? = try AVAudioFile(forWriting: temp, settings: settings, commonFormat: .pcmFormatInt16, interleaved: true)
        guard reader.startReading() else { throw reader.error ?? LocalFailure(message: "Не удалось открыть аудио.") }
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
            let count = AVAudioFrameCount(sample.numSamples)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { continue }
            buffer.frameLength = count
            let result = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList)
            guard result == noErr else { throw LocalFailure(message: "Ошибка преобразования аудио: \(result)") }
            try file?.write(from: buffer)
        }
        file = nil
        guard reader.status == .completed else { throw reader.error ?? LocalFailure(message: "Преобразование аудио прервано.") }
        let final = directory.appendingPathComponent("audio.wav")
        try? FileManager.default.removeItem(at: final)
        try FileManager.default.moveItem(at: temp, to: final)
    }
}
