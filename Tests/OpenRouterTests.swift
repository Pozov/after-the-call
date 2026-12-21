import Foundation
import AVFoundation
final class MockRouter: URLProtocol, @unchecked Sendable {
    static var status = 200
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        precondition(request.url?.host == "openrouter.ai")
        precondition(request.value(forHTTPHeaderField:"Authorization") == "Bearer test-key")
        let body = request.httpBody ?? request.httpBodyStream.map { stream -> Data in
            stream.open(); defer {stream.close()}; var data=Data(); var buffer=[UInt8](repeating:0,count:4096)
            while stream.hasBytesAvailable { let count=stream.read(&buffer,maxLength:buffer.count); if count<=0 {break}; data.append(buffer,count:count) }; return data
        } ?? Data()
        let json = try! JSONSerialization.jsonObject(with:body) as! [String:Any]
        precondition(json["model"] as? String == "openrouter/free")
        let provider=json["provider"] as! [String:Any]; let price=provider["max_price"] as! [String:Int]
        precondition(price["prompt"] == 0 && price["completion"] == 0)
        let response=HTTPURLResponse(url:request.url!,statusCode:Self.status,httpVersion:nil,headerFields:nil)!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data("{\"choices\":[{\"message\":{\"content\":\"result\"}}]}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
final class MockGroq: URLProtocol, @unchecked Sendable {
    static var status = 200
    static var calls = 0
    static var failOnCall = 0
    static var payload = "{\"text\":\"Привет\",\"segments\":[{\"start\":1.5,\"text\":\" Привет \"}]}"
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        precondition(request.url?.absoluteString == "https://api.groq.com/openai/v1/audio/transcriptions")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        precondition(request.value(forHTTPHeaderField: "Content-Type")!.hasPrefix("multipart/form-data; boundary="))
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 8192)
            while stream.hasBytesAvailable { let n = stream.read(&bytes, maxLength: bytes.count); if n <= 0 { break }; body.append(bytes, count: n) }
        }
        precondition(body.range(of: Data("whisper-large-v3-turbo".utf8)) != nil)
        precondition(body.range(of: Data("verbose_json".utf8)) != nil)
        precondition(body.range(of: Data("filename=\"audio.wav\"".utf8)) != nil)
        Self.calls += 1
        let code = Self.calls == Self.failOnCall ? 429 : Self.status
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
@main struct RouterTests {
    static func main() async throws {
        let config=URLSessionConfiguration.ephemeral; config.protocolClasses=[MockRouter.self]
        let client=OpenRouterClient(session:URLSession(configuration:config))
        let result=try await client.complete(transcript:"Отчёт готов",key:"test-key"); precondition(result == "result")
        for status in [401,402,429,503] {
            MockRouter.status=status
            do { _ = try await client.complete(transcript:"test",key:"test-key"); fatalError("Expected failure") }
            catch let failure as LocalFailure { precondition(!failure.message.isEmpty) }
        }
        do { _ = try await client.complete(transcript:"test",key:""); fatalError("Missing key accepted") }
        catch is LocalFailure {}
        print("OpenRouter request, free-only routing, missing key and HTTP errors passed")
        let groqConfig = URLSessionConfiguration.ephemeral; groqConfig.protocolClasses = [MockGroq.self]
        let session = URLSession(configuration: groqConfig)
        let groq = GroqClient(session: session)
        let segments = try await groq.transcribe(audio: Data("RIFFtest".utf8), key: "test-key")
        precondition(segments.count == 1 && segments[0].start == 1.5 && segments[0].text == "Привет")
        for status in [401, 403, 402, 413, 429, 503] {
            MockGroq.status = status
            do { _ = try await groq.transcribe(audio: Data(), key: "test-key"); fatalError("Expected failure") }
            catch is LocalFailure {}
        }
        MockGroq.status = 200
        let valid = MockGroq.payload
        for payload in ["not-json", "{\"text\":\"bad\",\"segments\":[{\"start\":-1,\"text\":\"bad\"}]}"] {
            MockGroq.payload = payload
            do { _ = try await groq.transcribe(audio: Data(), key: "test-key"); fatalError("Invalid response accepted") }
            catch is LocalFailure {}
        }
        MockGroq.payload = "{\"text\":\"\",\"segments\":[]}"
        let silent = try await groq.transcribe(audio: Data(), key: "test-key"); precondition(silent.isEmpty)
        MockGroq.payload = valid
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let wav = directory.appendingPathComponent("audio.wav")
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
        do {
            let file = try AVAudioFile(forWriting: wav, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000)!
            buffer.frameLength = 16000
            memset(buffer.int16ChannelData![0], 0, 32000)
            for _ in 0..<301 { try file.write(from: buffer) }
        }
        MockGroq.calls = 0; MockGroq.failOnCall = 2
        let runner = CloudRunner(session: session)
        do { _ = try await runner.transcribe(wav: wav, key: "test-key"); fatalError("Quota failure expected") }
        catch is LocalFailure {}
        precondition(MockGroq.calls == 2)
        let checkpoint = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("groq-transcript.json"))) as! [String: Any]
        let expectedStart = (checkpoint["nextFrame"] as! NSNumber).doubleValue / 16000 + 1.5
        MockGroq.failOnCall = 0
        let resumed = try await runner.transcribe(wav: wav, key: "test-key")
        precondition(MockGroq.calls == 3 && resumed.count == 2 && resumed[1].start == expectedStart && expectedStart > 300)
        let cached = try await runner.transcribe(wav: wav, key: "test-key")
        precondition(MockGroq.calls == 3 && cached.count == 2)
        print("Groq multipart, timestamps, HTTP/format errors, silence and quota-resume passed")
    }
}
