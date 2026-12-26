# Transcriptor X

### Private, studio-grade transcription for the Mac. Every word, every speaker, and nothing leaves your computer unless you say so.

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.0+-000000?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 14.0+"/>
  <img src="https://img.shields.io/badge/Swift-SwiftUI-FA7343?style=for-the-badge&logo=swift&logoColor=white" alt="Swift and SwiftUI"/>
  <img src="https://img.shields.io/badge/Engine-whisper.cpp_%2B_Core_ML-111111?style=for-the-badge" alt="whisper.cpp and Core ML"/>
  <img src="https://img.shields.io/badge/Processing-100%25_on--device-2E7D32?style=for-the-badge" alt="100% on-device"/>
  <img src="https://img.shields.io/badge/Release-v5.0.0-FF5E00?style=for-the-badge&logo=github&logoColor=white" alt="Release v5.0.0"/>
  <img src="https://img.shields.io/badge/License-Apache_2.0-E91E63?style=for-the-badge" alt="License"/>
</p>

<p align="center">
  <img src="docs/images/home.png" alt="Home of Transcriptor X: drop a file, paste a link or record, with the options below" width="860"/>
  <img src="docs/images/document.png" alt="A conversation with two speakers: times, clean or verbatim text, and the map of turns in the player" width="860"/>
</p>

Transcriptor X turns meetings, lectures, interviews, podcasts and videos into clean, searchable, speaker-labelled text, and lets you dictate into any app with a single key. It is a native SwiftUI app that runs the whole pipeline on your Mac: neural noise removal, speech recognition on the Neural Engine with Parakeet, Cohere Transcribe and Whisper, speaker identification, local AI summaries and translation, an editor that follows the audio word by word, and export to eleven formats. No accounts, no cloud, no telemetry.

---

## Contents

- [Why it stands out](#why-it-stands-out)
- [Everything it does](#everything-it-does)
- [Dictation anywhere](#dictation-anywhere)
- [Who said what, measured](#who-said-what-measured)
- [Under the hood](#under-the-hood)
- [Engineering highlights](#engineering-highlights)
- [Models](#models)
- [Install](#install)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [Privacy](#privacy)
- [Your data on disk](#your-data-on-disk)
- [Tech stack](#tech-stack)
- [License](#license)

---

## Why it stands out

- **Truly local.** The speech models, the speaker models, noise removal, summaries and translation all run on your Mac. Your recordings are never uploaded anywhere.
- **Knows who is talking.** On-device speaker identification with a pyannote-style pipeline, assigned word by word, so a question and its answer inside the same sentence get two different speakers.
- **Built to be used every day.** Drop a file, paste a link or press Record. Each option has one row that says what it does, and the same settings live in Home and in Settings, always in sync.
- **Dictate into any app.** Hold a shortcut, speak, release, and the text appears where your cursor is, with a calm animated capsule that shows your voice.
- **An editor that listens with you.** Words light up as the audio plays. Click any word to jump there. Split, merge, favourite, find and replace, fix the timing.
- **Hears more than 1,600 languages.** 25 with Fast, 99 with Universal, and the rest with "More languages". If the chosen model does not hear a language, the app uses one that does and says so.
- **Never loses work.** A serial job queue with write-ahead recovery: if the Mac shuts down mid-recording or mid-transcription, it picks up where it left off.
- **Feels like a Mac app.** Menu bar presence, an optional Dock-free mode, native menus and shortcuts, VoiceOver support, Reduce Motion respected, and every text in Spanish and English. The first launch asks for the language.

---

## Everything it does

### Bring in anything

| | |
|---|---|
| **Files** | `.mp3`, `.m4a`, `.wav`, `.flac`, `.aiff`, `.mp4`, `.mov` and more with nothing else installed; `.mkv`, `.webm` and `.ogg` with FFmpeg. Drag several at once, reorder them, and they queue up. |
| **Links** | Paste a YouTube (or other supported) URL. The subtitles of a YouTube video can be used as they are, with their times; otherwise the audio is downloaded with `yt-dlp` and transcribed locally, with real progress and clear, specific errors. The document takes the title of the page. |
| **Recording** | Microphone, Mac audio (Zoom, Teams, videos) via ScreenCaptureKit, or both together in **Meeting mode** (dual-source recording, echo cancellation, ducking, and each side transcribed apart, so nothing is lost when people speak at once). Floating recording panel with live level meters. |
| **Meetings** | Notices when Zoom, Teams, Discord, FaceTime or a Slack huddle opens and offers to record. It can name the recording after the calendar event that is on. |
| **Watched folders** | Point it at a folder and new recordings are transcribed automatically with debounced write verification and optional automatic export. |

### Clean audio first

Each option is a row on the home screen, with one sentence that explains it:

- **Reduce noise.** DeepFilterNet for fans, traffic and echo, or Demucs, on the GPU, to separate voices from music. Its model (421 MB) is downloaded the first time.
- **Even out volume.** EBU R128 loudness normalisation, so quiet speakers come through.
- **Skip silences.** Silero voice activity detection, for Whisper: faster, and no invented sentences in the gaps.
- **Clean text & filter hallucinations.** More than 90 phrases that Whisper invents, and the sounds that it describes, are left out, consecutive deduplication, global regex text replacements, and in-document Undoable cleanup.
- **Who's speaking.** On-device speaker identification.
- **Translate to English.** Whisper writes the transcript straight in English.

Presets for **Lecture**, **Podcast** and **Interview** set the model and options in one click. The language is detected automatically by default, before transcribing, among 107.

### Edit like a pro

- Word-level timestamps: the current word is highlighted as the audio plays, and the view follows playback.
- Interactive segment translations: switch between Original, Translated, and Bilingual side-by-side views with full word sync.
- Transcription anomaly detection: flags speech left without text, long empty parts and loops, with direct re-transcription actions.
- Smart paragraph breaks: natural reading flow formed from speaker turns, silence pauses (>=3s), and length thresholds.
- Click to seek, play or pause from the keyboard, skip 5 seconds back or forward, change speed.
- Split at the cursor, merge segments, undo edits, restore the original text of a segment.
- Favourites with next/previous navigation, a "favourites only" view, find and replace across the document.
- Adjust timings, rename speakers and give each one a colour.

### Understand it with local AI

An inspector next to the document brings:

- **Speakers.** Who spoke and for how long, with names you choose. If you turn on *Voices you know*, someone you named in one recording is suggested in the next ones. The app asks, and never puts the name by itself.
- **Notes.** Decisions, tasks with their person, and open questions, or your own template. What you write while you record guides them. Each note leads to the moment where it is said, and a note that the text does not say is left out.
- **AI.** A suggested title, a summary, tags, and a chat with your transcript. Runs on Apple Foundation Models, Ollama or LM Studio, on your Mac. If you choose an Ollama model that works in the cloud, the app says so and sends it nothing until you allow it.
- **Translation.** Three engines: Apple's on-device Translation framework, Whisper, or your local language model. Persistent segment-based translations, bilingual view in the editor, and localized exports.
- **Details.** Duration, model, language, options used and file information.

### Find it later

A history with full-text search across every transcript (SQLite FTS5), grouped by date, with a "Recently Deleted" bin that keeps documents for the period you choose.

**Ask your History** (⇧⌘J) answers a question about all your recordings and cites each document with its minute. It searches by meaning, also across languages, with EmbeddingGemma 2 on your Mac (585 MB, optional). Without it, it searches the words.

### Take it anywhere

Eleven export formats from one shared document model: **Text**, **Markdown**, **Word**, **Web (HTML)**, **PDF**, **SubRip (SRT)**, **WebVTT**, **CSV**, **JSON**, **Avid (CMX3600 EDL)** for editors, and the **`.transcriptor` project** package that keeps text, audio and edits together and reopens with a double click, also on another Mac. PDFs have dark text on white, with the title and the number on every page. Each format has its own options: speakers, timestamps, grouping, milliseconds, favourites only, dedicated translated language selector, and smart paragraph breaks.

### Automate it

- **`tx` command-line tool:** `tx transcribe meeting.m4a --format srt --language es`, running through the app's own queue.
- **`transcriptorx://` URL scheme** to open the app or transcribe a link from scripts and Shortcuts.
- **Obsidian, or any folder.** A Markdown note with properties, by hand or each time a transcription ends. It never writes over another file.
- **Shortcuts.** Run one of yours when a transcription ends, or use the actions of the app: transcribe a file, get the last transcription, search in the history.
- **Agents, with `tx mcp`.** Claude and other MCP clients can list, search and read your history, and never change it. It is off until you turn it on in Settings › Automation. An agent that works in the cloud receives the text that it reads.

  ```bash
  claude mcp add transcriptor -- ~/.local/bin/tx mcp
  ```

- **On-screen captions** that follow a recording live.
- **Self-hosted updates** with Sparkle and a signed appcast. No telemetry.

### Always one click away

- A menu bar item with recording, queue, dictation and "copy last dictation".
- **Hide from Dock** so Transcriptor X lives only in the menu bar.
- Keep it running in the background when the window closes, so dictation, recordings and the queue stay available.
- Settings is one click away from the toolbar.

---

## Dictation anywhere

Inspired by the open-source [Handy](https://github.com/cjpais/Handy) and rebuilt in Transcriptor X's style.

- **One shortcut, three ways to use it.** *Automatic*: hold to talk and release to paste, or tap to start and tap again to paste. *Hold*: dictate only while the key is down. *Press*: one press to start, one to finish. Record any combination, with conflicts detected.
- **Esc cancels**, while you speak and even while it transcribes.
- **A capsule that shows your voice.** A pulsing dot, nine bars that follow your level, and a button to cancel. It widens into a spinner while the model works, and shows at the bottom, at the top, or not at all.
- **It pastes and puts things back.** The text is pasted with ⌘V and your clipboard is restored afterwards. It can also type character by character for fields that block pasting, or just copy. Optionally it presses Return or ⌘Return for you in chats.
- **Clean text.** Removes filler words such as "uh", "um", "eh" and "mmm", collapses stutters, strips `[BLANK_AUDIO]`, and can add a trailing space so you can keep dictating.
- **Spoken punctuation.** Natural Spanish and English punctuation ("punto", "coma", "nueva línea", "period", "comma", etc.) with contextual spacing and phrase protection ("en punto", "a punto de").
- **Dictation history.** Atomic history store with configurable retention policies (ephemeral, 1 hour, 1 day, 1 week, 1 month) and quick menu bar access.
- **A style for each app.** Message, Email, Notes, Code or Literal, chosen by the app in front and never by looking at the screen. The AI only adds signs and lines: the words are the ones you said. If it takes more than a second, your text is pasted as it is. Off by default.
- **Edit by voice.** Select a text anywhere, press the shortcut with ⇧ and say what to do: "make it shorter", "translate it into Spanish". If the AI does not answer, nothing changes. Off by default.
- **Learns your words.** When you fix a name or a term, the app asks whether to save it for the next time.
- **Optional local AI polish.** Formatting and cleanup powered by local LLMs with length ratio safeguards and fallback to raw text.
- **Yours to tune.** Pick a microphone, a model and a language just for dictation, a list of words it should spell right (names, brands, jargon), start and stop sounds with volume, and muting the speakers while you talk.
- **Private by design.** Dictations are kept only according to your chosen history retention policy and never leave your Mac.

---

## Who said what, measured

Speaker identification uses [FluidAudio](https://github.com/FluidInference/FluidAudio)'s offline pipeline (pyannote community-1 segmentation, WeSpeaker embeddings, VBx clustering) on Core ML, then assigns a speaker to every word.

It was validated on a real 92-minute Zoom meeting with eight people, scored against Zoom's own per-participant transcript. A reproducible harness in [`Tools/DiarizationBench`](Tools/DiarizationBench) runs FluidAudio and [speakrs](https://github.com/avencera/speakrs) on the same audio:

| Engine | Speakers found | Speaker confusion | Time for 92 min | Peak memory |
|---|---:|---:|---:|---:|
| **FluidAudio (shipping)** | 8 of 8 | 0.1% | 18 s | 1.0 GB |
| FluidAudio, high precision | 8 of 8 | 0.1% | 34 s | 1.2 GB |
| speakrs Core ML | 8 of 8 | 0.1% | 15 s | 3.2 GB |

On that meeting, **99.8% of the 13,524 transcript words carry the right speaker.**

---

## Under the hood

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
    ED --> AI["Local AI<br/>Apple Foundation Models · Ollama · LM Studio"]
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

---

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

---

## Models

Models are downloaded on demand from Settings › Models, which has two modes.

**Simple** shows three models. New installations start here, with Fast chosen:

| Level | Model | Word errors in Spanish | One hour of audio | Size | Languages |
|---|---|---:|---:|---:|---:|
| **Fast** | Parakeet Ultra | 3.2% | 16 s | 595 MB | 25 |
| **Quality** | Cohere Transcribe 2.0 Nano | 2.8% | 43 s | 510 MB | 14 |
| **Best quality** | Cohere Transcribe 2.0 | 2.1% | 2 min 20 s | 4.3 GB | 14 |

Measured with the app on an M4 Pro with 24 GB: 350 sentences of Spanish FLEURS read aloud, in one 80-minute file, and a 92-minute meeting with speakers for the time. Real conversations have more errors with every model. The Cohere models need macOS 15 or later, and Best quality uses about 4.7 GB of memory while it works. For a language that the chosen model does not hear, the app uses Universal and says so.

**Advanced** shows every model, one for each task (files, recording, live captions and dictation), Automatic, and the options of each engine:

| Name | Model | Size | Best for |
|---|---|---:|---|
| More languages | Omnilingual ASR (Meta) | 2 GB | More than 1,600 languages, without punctuation |
| Universal | Whisper `large-v3` | 3.1 GB | 99 languages, and translating into English |
| Turbo | Whisper `large-v3-turbo` | 1.6 GB | 99 languages, faster |
| Live | Nemotron 3.5 ASR Streaming | about 600 MB | Text and captions while you record |
| Fast v3 | Parakeet TDT 0.6B v3 | 483 MB | The earlier version of Fast |
| English only | Parakeet TDT 0.6B v2 | 480 MB | English |
| English Turbo | `distil-large-v3` | 1.5 GB | English, close to Universal |
| Classic, Accurate, Standard, Lightweight, Express | Whisper `large-v2`, `medium`, `small`, `base`, `tiny` | 75 MB to 2.9 GB | Older Whisper models |

How long a model stays in memory can be chosen too, and a model at work is never unloaded.

Speaker models (FluidAudio Core ML, CC-BY-4.0) download the first time you identify speakers.

---

## Install

**Requirements:** macOS 14 Sonoma or later. Apple Silicon is required.

### Download

Get **`TranscriptorX-5.0.0.dmg`** from [Releases](https://github.com/alexbernaldo/TranscriptorX/releases/latest), open it and drag Transcriptor X to Applications. The app is not notarised by Apple, so macOS blocks it the first time:

1. Open Transcriptor X. macOS says that it cannot check it. Close that message.
2. Go to **System Settings › Privacy & Security**, scroll down to **Security** and click **Open Anyway**.
3. Confirm with your password or Touch ID, and click **Open Anyway** once more.

On macOS 14 you can also right-click the app and choose **Open**. After the first time it opens as any other app, and it updates itself.

Nothing else is needed to transcribe. The first launch asks for the language and the model, and then the app is ready. Two optional tools are asked for only when something needs them: FFmpeg, for mkv, webm and ogg files and the audio filters, and yt-dlp, for links.

### Build from source

```bash
git clone https://github.com/alexbernaldo/TranscriptorX.git
cd TranscriptorX
bash scripts/fetch_binaries.sh          # DeepFilterNet into TranscriptorNative/AudioEngine/lib

xcodebuild -project TranscriptorNative.xcodeproj \
  -scheme TranscriptorNative -configuration Release \
  -destination 'platform=macOS' -derivedDataPath ./DerivedData-CI build
```

Builds are signed with a local identity named `Transcriptor X Code Signing`. Create your own self-signed code-signing certificate with that name, or change `CODE_SIGN_IDENTITY` in the project to `-` for ad-hoc signing.

Package the drag-to-Applications disk image (localised background, Finder layout):

```bash
python3 scripts/build_dmg.py --app "DerivedData-CI/Build/Products/Release/Transcriptor X.app"
```

Install the command-line tool with `scripts/install_cli.sh`.

---

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌘N | New transcription |
| ⌘O | Open audio or video |
| ⇧⌘L | Transcribe from a link |
| ⌘. | Stop recording |
| ⌃⌥Space | Dictate (configurable) |
| ⌃⌥⇧Space | Edit the selected text by voice, when it is on |
| ⇧⌘E | Export |
| ⇧⌘S | Save as project |
| ⇧⌘C | Copy transcript |
| ⌘F / ⌥⌘F | Find / find and replace |
| ⇧⌘F | Search the history |
| ⇧⌘J | Ask your history |
| ⌥⌘P | Play or pause |
| ⌥⌘← / ⌥⌘→ | Back / forward 5 seconds |
| ⌘L | Back to the playback position |
| ⌥↩ | Split at the cursor |
| ⌘D | Mark as favourite |
| ⇧⌘T | Adjust timings |
| ⌥⌘I | Show or hide the inspector |
| ⌘, | Settings |
| ⌘U | Check for updates |

---

## Privacy

- Everything is processed on your Mac. The only network traffic is what you start yourself (model downloads, links you paste, first-time setup), plus a daily check of a plain `appcast.xml` for updates.
- Two things can send text out, and both are off until you allow them: an Ollama model that works in the cloud, and an agent that reads your history with `tx mcp`.
- Voices you know: only the voices of the people you name are saved, on this Mac and never in what you export. It is off by default, and you can delete each one. Ask people before you save their voice.
- No accounts, analytics, telemetry or ads.
- Permissions are used only for what they say: Microphone for recording and dictation, Screen Recording for the Mac's own audio, Accessibility only to paste dictated text, and Calendar only to name meeting recordings.
- Dictations are not documents of the history. Settings › Dictation keeps the last ones for the time you choose there, or none.
- “Delete Permanently” removes the text, the saved audio and the original of a recording.

---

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

---

## Tech stack

| Layer | Technology |
|---|---|
| App | Swift, SwiftUI, AppKit, Combine |
| Speech recognition | Parakeet, Cohere Transcribe and Nemotron on Core ML with FluidAudio, whisper.cpp, Silero VAD |
| Speakers | FluidAudio (pyannote community-1, WeSpeaker, VBx) on Core ML |
| Audio | FFmpeg, DeepFilterNet, Demucs, AVFoundation, ScreenCaptureKit, CoreAudio |
| Local AI | Apple Foundation Models, Apple Translation, Ollama, LM Studio, EmbeddingGemma 2 |
| Storage | SQLite (WAL, FTS5) |
| Links | yt-dlp |
| Updates | Sparkle 2 with EdDSA-signed appcast |
| Tooling | XCTest, Swift Package Manager, a Rust and Python benchmark harness |

---

## License

Transcriptor X is open source under the **Apache License 2.0**: anyone can use, change and share it, also at work, keeping the license and the copyright notice. See [`LICENSE`](LICENSE) and [`NOTICE`](NOTICE).

The models have their own licenses. The weights of HTDemucs, which isolates the voice, were first offered for research only and are now published as MIT: check them before commercial use.

Third-party components (whisper.cpp, FluidAudio and its models, DeepFilterNet, Demucs, FFmpeg, yt-dlp, Sparkle and others) and their licenses are listed in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) and [`licenses/`](licenses/).
