# After The Call

A local-first macOS app for recording calls, transcribing audio, generating summaries, extracting action items, and searching past conversations. The native interface is in Russian.

![Application window](docs/app-window.png)

## Features

- Record the microphone and system audio with AVFoundation and ScreenCaptureKit. No screen video is saved.
- Import existing audio recordings.
- Transcribe speech with Whisper Small Q5_1 through whisper.cpp.
- Generate summaries, decisions, completed work, and future tasks with Qwen3 4B Q4_K_M through llama.cpp.
- Search transcripts and notes, play audio fragments, check off tasks, and export notes.
- Quit completely when closing the window or pressing Command-Q. Inference engines run sequentially without a persistent server.

After the initial resource download, processing works offline without cloud APIs, subscriptions, or API keys. Recordings are stored in `~/Library/Application Support/Aftercall/`. Personal recordings and model weights are not included in this repository.

## Requirements

- Apple Silicon Mac running macOS 14 or later.
- Xcode Command Line Tools: `xcode-select --install`.
- CMake for the C++ inference engines, for example `brew install cmake`.
- Approximately 2.7 GB for the finished app, plus space for engine sources, build artifacts, and recordings.

The compact models were selected for an M1 Mac with 8 GB of memory. Processing speed depends on recording length and available resources.

## Build from source

```sh
git clone https://github.com/Pozov/after-the-call.git
cd after-the-call
chmod +x build.sh scripts/*.sh
./scripts/prepare-resources.sh
./build.sh
open '.build/After The Call.app'
```

Resource preparation downloads whisper.cpp `v1.7.6`, llama.cpp `b6000`, and both models. It builds the engines with Metal support and verifies model SHA256 checksums. The resulting `.build/After The Call.app` uses an ad-hoc local signature. Apple Developer signing and notarization are not included.

If a complete copy of the app is already installed, reuse its resources instead of downloading them again:

```sh
chmod +x build.sh scripts/*.sh
./build.sh --resources-from '/Applications/After The Call.app'
```

Move the finished app to Applications and keep its icon in the Dock if desired.

## Usage

1. Connect headphones and inform participants that you are recording.
2. Click the record button. Allow microphone access and, for other participants' audio, screen recording access in macOS privacy settings. Screen capture permission is used for audio; no video is saved.
3. End the recording after the call and wait for local processing.
4. Select the call and open the summary, tasks, or transcript tab.

When quitting during a recording, the app offers to save audio first. When quitting during inference, it offers to stop processing. The app does not start automatically at login.

## Tests

```sh
./scripts/test-ui.sh
# Integration test with the public samples/jfk.wav file from whisper.cpp:
./scripts/test-core.sh '.build/After The Call.app' '.cache/whisper.cpp-1.7.6/samples/jfk.wav'
```

UI tests use temporary libraries and a synthetic recorder without accessing the microphone. They check control visibility, tabs, and recording flush before exit. The integration test checks audio conversion, transcription, Russian task extraction, persistence, search, and child-process cancellation. Real call recording and macOS permission dialogs must be tested separately on the target Mac.

## Project structure

- `Sources/App.swift` — AppKit interface and application lifecycle.
- `Sources/Audio.swift` — audio capture and preparation.
- `Sources/Inference.swift` — local engine processes, transcription, and summaries.
- `Sources/Library.swift` — JSON library, text search, and processing state.
- `Tests/` — integration and native UI regression tests.
- `Resources/` — app metadata, icon, and third-party licenses.

## Limitations

This early version does not identify speakers automatically or provide semantic search. Long conversations are processed in chunks. Models can make mistakes with names, deadlines, and action items; verify important agreements against the original recording. Temporary capture and conversion files can be substantially larger than the compressed recording archive.

## Dependencies and licenses

whisper.cpp and llama.cpp use the MIT license; Qwen3 uses Apache 2.0. Their license texts are included in `Resources/Licenses/`. Models are downloaded from the [Whisper](https://huggingface.co/ggerganov/whisper.cpp) and [Qwen3](https://huggingface.co/Qwen/Qwen3-4B-GGUF) repositories. A separate license for this project's own source code has not been selected.
