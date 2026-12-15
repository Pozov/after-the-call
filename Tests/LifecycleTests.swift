import AppKit

@MainActor final class RecordingStub: RecordingSession {
    let marker:URL
    init(marker:URL){self.marker=marker}
    func stop() async throws {
        try await Task.sleep(nanoseconds:100_000_000)
        try "recording flushed".write(to:marker,atomically:true,encoding:.utf8)
    }
}
@main struct LifecycleTests {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.prohibited)
        let delegate=AppDelegate();app.delegate=delegate
        let directory=URL(fileURLWithPath:CommandLine.arguments[1])
        let library=Library(rootOverride:directory);AppDelegate.library=library
        if CommandLine.arguments.contains("--recording") {
            let call=Call(title:"Recording exit test");library.calls=[call];library.selection=call.id
            library.recording=true;library.busy=false;library.elapsed=12
            library.recorder=RecordingStub(marker:directory.appendingPathComponent("flushed.txt"))
        }
        let controller=CallWindowController(library:library)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.5){controller.window!.performClose(nil)}
        DispatchQueue.global().asyncAfter(deadline:.now()+8){fputs("FAIL: exit timeout\n",stderr);exit(1)}
        withExtendedLifetime((delegate,library,controller)){app.run()}
    }
}
