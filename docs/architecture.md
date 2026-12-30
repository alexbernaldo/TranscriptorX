# How Transcriptor X works

[Back to the README](../README.md)

## The pipeline

```mermaid
flowchart TD
    UI["SwiftUI workspace<br/>Home · editor · inspector · settings"] --> WS["WorkspaceState + LibraryStore"]
    WS --> JM["JobManager<br/>serial queue, priorities, recovery"]
    JM --> PRE["AudioPreprocessor<br/>AVFoundation, or FFmpeg for mkv, webm, ogg and filters"]
    PRE --> DF["DeepFilterNet"]
    PRE --> DM["Demucs<br/>on Core ML"]
    PRE --> LN["loudnorm EBU R128"]
    JM --> WH["Engines inside the app<br/>Parakeet · Cohere · whisper.cpp"]
    WH --> MAP["Second listen<br/>speech left without text is heard again"]
    MAP --> SP["SpeakerDiarizationService<br/>FluidAudio on Core ML"]
    SP --> AS["SpeakerAssignment<br/>word-level, split where the speaker changes"]
    AS --> DB["TranscriptionDatabase<br/>SQLite WAL + FTS5"]
    DB --> ED["DocumentEditor + PlaybackController"]
    ED --> AI["Local AI<br/>Apple Foundation Models · Qwen 3.5 · Ollama · LM Studio"]
    ED --> EX["ExportEngine<br/>11 formats + .transcriptor package"]
    REC["SystemAudioRecorder<br/>mic + ScreenCaptureKit"] --> JM
    URL["URLTranscriptionService<br/>subtitles or yt-dlp"] --> JM
    DIC["DictationManager<br/>global hotkey → engine → paste"] --> WH
    CLI["tx CLI · transcriptorx:// · watched folders"] --> JM
    JM -.-> RM["RecoveryManager<br/>write-ahead manifests"]
```

**What happens when you press Transcribe:**

1. The file joins a serial queue. You can reorder it or put it first with ⌥. A manifest is written so the job survives a crash.
2. The audio is read as 16 kHz mono, without other programs for the usual formats. Noise removal, voice isolation and loudness normalisation run if you chose them.
3. The chosen engine transcribes inside the app, with the model loaded once. Whisper hears only the speech, in blocks of up to 30 seconds, and segments reach the screen as each block ends.
4. Speech that was left without text is heard a second time.
5. FluidAudio finds the speakers and every word gets the speaker that overlaps it most; segments split where the speaker changes.
6. The document is stored in SQLite and indexed for search, and the editor opens it with the audio ready to play.

## Engineering highlights

- **Word-accurate speakers.** Every block of speech keeps its place in the original recording, so word times, speakers and playback highlighting stay on the same clock.
- **Measured, not guessed.** Engine choices are backed by a benchmark harness (Swift plus Rust) with DER, JER, purity and coverage scoring against a real reference, and a word-level assignment evaluator.
- **Crash-safe queue.** Write-ahead manifests for recordings and jobs; interrupted work comes back as recoverable rows on the next launch.
- **Fast, durable library.** SQLite in WAL mode with a contentless FTS5 index for instant search across hours of text.
- **One source of truth for settings.** The options of Home and Settings › Transcription read and write the same defaults, live in both directions.
- **Permissions that survive updates.** Builds are signed with a stable identity, so macOS keeps Microphone, Accessibility and Screen Recording access from one version to the next. Hardened runtime with exactly the entitlements it needs.
- **Native to the core.** Non-activating panels for the dictation capsule and recording panel, Carbon hotkeys with press and release for hold-to-talk, CoreAudio output muting, clipboard snapshot and restore, a Unix-socket server for the CLI.
- **Accessible.** VoiceOver labels and announcements throughout, Reduce Motion and Reduce Transparency honoured, every animation interruptible and under 300 ms where it is part of a task.
- **Tested.** Unit tests cover editor operations, formatting, speaker assignment, speech blocks, language detection, dictation text clean-up and shortcuts.

## Your data on disk

```
~/Library/Application Support/
├── FluidAudio/Models/     Parakeet, Cohere and Nemotron models
├── Transcriptor/
│   ├── whisper.cpp/       Whisper models and their Core ML encoders
│   ├── diarization/       speaker models (Core ML)
│   ├── models/            languages, meaning and voice isolation models
│   ├── Manifests/         write-ahead manifests for in-flight work
│   ├── Recovered/         audio and text recovered after a crash
│   ├── TempRecordings/    recordings, until their document is deleted for good
│   └── Logs/              structured logs, exportable from the Help menu
└── TranscriptorNative/
    ├── transcriptions.sqlite   history, search indexes and the voices you save
    └── audio/                  audio kept with each transcript
```

## Tech stack

| Layer | Technology |
|---|---|
| App | Swift, SwiftUI, AppKit, Combine |
| Speech recognition | Parakeet, Cohere Transcribe and Nemotron on Core ML with FluidAudio, whisper.cpp, Silero VAD |
| Speakers | FluidAudio on Core ML: Nemotron 3 Diarization for up to eight people, and pyannote community-1, WeSpeaker and VBx for more and to compare voices |
| Audio | FFmpeg, DeepFilterNet, Demucs, AVFoundation, ScreenCaptureKit, CoreAudio |
| Local AI | Apple Foundation Models, Apple Translation, Qwen 3.5 with Kapitsa in its own process, Ollama, LM Studio, EmbeddingGemma 2 |
| Storage | SQLite (WAL, FTS5) |
| Links | yt-dlp |
| Updates | Sparkle 2 with EdDSA-signed appcast |
| Tooling | XCTest, Swift Package Manager, a Rust and Python benchmark harness |
