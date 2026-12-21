# After The Call

A native macOS app for recording calls, transcribing audio, generating summaries and action items, and searching past conversations. The interface is in Russian.

## Versions

- **API version (this branch):** Groq transcription and OpenRouter summaries. No model downloads; your own API keys and internet access are required.
- **Local-model version:** available in the separate [`after-the-call-local` repository](https://github.com/Pozov/after-the-call-local). Follow that repository’s setup instructions to download and run models on your Mac.

![Application window](docs/app-window.png)

## Features

- Record microphone and system audio with AVFoundation and ScreenCaptureKit. No screen video is saved.
- Import existing audio recordings.
- Transcribe audio with Groq's `whisper-large-v3-turbo` API.
- Generate summaries, decisions, completed work and future tasks through OpenRouter's `openrouter/free` router, with a zero-price provider limit and no paid fallback.
- Search transcripts and notes, play audio fragments, check off tasks and export notes.
- Quit completely with the window's close button or Command-Q; no background inference server.

## Setup

Requires an Apple Silicon Mac with macOS 14 or later and an internet connection for processing. No local models, inference engines or model downloads are required.

1. Create your own [Groq API key](https://console.groq.com/keys) and [OpenRouter API key](https://openrouter.ai/settings/keys).
2. Open Settings in the app, enter both keys and save. Keys are stored in macOS Keychain, never in the repository. Clear a field and save to remove its key.
3. Use Groq's Free plan without enabling paid billing. The app cannot detect your Groq billing plan or enforce a free plan on a paid account.

Free services have quotas and availability limits. Groq currently documents 30 minutes of Whisper audio per hour and two hours per day on the Free plan; check your account's actual limits. OpenRouter free model availability and quotas can change. If a limit is reached, wait and retry processing. Completed transcription chunks are saved so they do not have to be uploaded again. Free access is not unlimited or guaranteed.

See the [Groq limits](https://console.groq.com/docs/rate-limits) and [OpenRouter free router documentation](https://openrouter.ai/docs/guides/routing/routers/free-router).

## Privacy and storage

Processing sends audio to Groq and transcript text to OpenRouter and its selected provider. Their data policies apply. Recordings, transcripts and notes are also stored on your Mac in `~/Library/Application Support/Aftercall/`. Recording and importing audio does not require an API key; processing does. Previously saved calls are not automatically reprocessed. Personal recordings and credentials are excluded from this repository.

## Build from source

Install Xcode Command Line Tools with `xcode-select --install`, then:

```sh
git clone https://github.com/Pozov/after-the-call.git
cd after-the-call
./build.sh
open '.build/After The Call.app'
```

The build uses Apple's frameworks and an ad-hoc local signature. Apple Developer signing and notarization are not included. Move the app to Applications and keep its icon in the Dock if desired. Build artifacts and recordings require additional disk space; there are no gigabytes of model weights.

## Usage

1. Open Settings and save your two API keys.
2. Connect headphones and inform participants that you are recording.
3. Click Record. Allow microphone access and screen recording access for other participants' audio. The latter permission captures system audio; no video is saved.
4. Stop the recording and wait for processing, or import an audio file.
5. Select the call and open its summary, tasks or transcript tab. If processing fails, the audio remains saved; retry later.

When quitting during a recording, the app offers to save audio first. When quitting during processing, it offers to cancel API requests. The app does not start automatically at login.

## Tests

```sh
./scripts/test-api.sh
./scripts/test-core.sh
./scripts/test-ui.sh
```

API tests use mocked responses and no credentials. Core tests check synthetic audio conversion, archiving, persistence and Russian search. UI tests check control visibility, tabs and recording flush before exit using a synthetic recorder. Real API availability, call recording and macOS permission dialogs must be tested separately on the target Mac.

## Project structure

- `Sources/App.swift` — AppKit interface and application lifecycle.
- `Sources/Audio.swift` — audio capture and preparation.
- `Sources/Groq.swift` — transcription, audio chunking and resumable processing.
- `Sources/OpenRouter.swift` — free summary requests and Keychain settings.
- `Sources/Inference.swift` — summary parsing and action item extraction.
- `Sources/Library.swift` — JSON library, text search and processing state.
- `Tests/` — API, audio and native UI tests.

## Limitations

This early version does not identify speakers automatically or provide semantic search. Long conversations are processed in chunks; words at chunk boundaries can be missed. Models can make mistakes with names, deadlines and action items. Verify important agreements against the recording. Temporary capture and conversion files can be substantially larger than the compressed audio archive. A separate license for this project's own source code has not been selected.
