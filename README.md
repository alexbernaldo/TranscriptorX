<p align="center"><img src="docs/images/icon.png" alt="" width="128"></p>

<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/wordmark-dark.svg">
    <img src="docs/images/wordmark-light.svg" alt="Transcriptor X" width="360">
  </picture>
</h1>

<p align="center">
  <strong>Turn recordings into text, and dictate into any app, on your Mac.</strong><br>
  Free, open source and without an account. Your audio is not uploaded.
</p>

<p align="center">
  <a href="https://github.com/alexbernaldo/TranscriptorX/releases/latest"><img src="https://img.shields.io/github/v/release/alexbernaldo/TranscriptorX?style=for-the-badge&label=Download&color=FF5E00&logo=apple" alt="Download the latest version"></a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-555" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple%20Silicon-required-555" alt="Apple Silicon required">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/alexbernaldo/TranscriptorX?color=555" alt="License: Apache 2.0"></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/document-dark.png">
    <img src="docs/images/document-light.png" alt="A meeting transcribed by Transcriptor X, with the names of its three speakers and, beside it, a summary with the decisions and the tasks" width="860">
  </picture>
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#what-you-can-do">Features</a> ·
  <a href="#models">Models</a> ·
  <a href="#privacy">Privacy</a> ·
  <a href="#questions">Questions</a> ·
  <a href="#documentation">Documentation</a>
</p>

## Install

You need a Mac with Apple Silicon (M1 or later) and macOS 14 Sonoma or later.

1. Download the `.dmg` file from the [latest release](https://github.com/alexbernaldo/TranscriptorX/releases/latest).
2. Open it and drag **Transcriptor X** to **Applications**.
3. Open the app and follow the steps below, which are needed only once.

### The first time you open it

> [!IMPORTANT]
> Transcriptor X is **not notarized by Apple**, so Apple has not checked it and macOS blocks it the first time. Download it only from the [releases of this repository](https://github.com/alexbernaldo/TranscriptorX/releases).

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/first-open-dark.png">
    <img src="docs/images/first-open-light.png" alt="Three steps: try to open the app and close the message, go to Privacy and Security in System Settings, and click Open Anyway" width="860">
  </picture>
</p>

1. Open Transcriptor X from Applications. macOS says that it cannot check the app. Close the message.
2. Go to **System Settings › Privacy & Security**, scroll down to **Security** and click **Open Anyway**.
3. Confirm with your password or Touch ID, and click **Open Anyway** again.

On macOS 14 you can also Control-click the app, choose **Open** and confirm. Apple explains the risks and the steps in [Open a Mac app from an unknown developer](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unidentified-developer-mh40616/mac).

<details>
<summary>Check your download first (optional)</summary>

Run this in Terminal and compare the result with the SHA-256 that the release page shows next to the file:

```bash
shasum -a 256 ~/Downloads/TranscriptorX-*.dmg
```

</details>

The first launch asks for the language of the app, English or Spanish, and downloads a model. After that, the app updates itself.

## What you can do

### Transcribe files, links and meetings

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/home-dark.png">
    <img src="docs/images/home-light.png" alt="The start screen: drag a file, paste a link or record" width="780">
  </picture>
</p>

- Drag audio or video, paste a link, or record the microphone and the sound of the Mac.
- Record a meeting with your voice and the others apart, so you and they can speak at the same time. Two people at once in the same microphone, or both in the call, can still lose words.
- Read the text while you record. When you stop, it is ready, and you can improve it with one more listen and undo that if you prefer the first one.
- Tell the speakers apart, clean the text and skip the silences.
- Add several files to the queue. If the Mac shuts down, the work can be recovered.

### Read and correct while you listen

<p align="center"><img src="docs/images/playback.gif" alt="The word that sounds is highlighted while the recording plays" width="720"></p>

Click a word to hear it. Split and join sentences, name the speakers, search and replace, and mark what matters.

### Ask all your recordings

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/ask-dark.png">
    <img src="docs/images/ask-light.png" alt="A question about the history, with an answer that cites the recording and the minute" width="780">
  </picture>
</p>

Ask a question and get an answer with the recording and the minute it comes from. The AI can also write a summary with the decisions and tasks, and translate. Check what it writes: it can be wrong.

The AI needs Apple Intelligence, on macOS 26 or later, or [Ollama](https://ollama.com) or [LM Studio](https://lmstudio.ai) on your Mac. Everything else works without it.

### Dictate into any app

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/dictation-dark.png">
    <img src="docs/images/dictation-light.png" alt="The dictation capsule over a text field" width="720">
  </picture>
</p>

Hold <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>Space</kbd>, speak and release. The text is written where your cursor is.

### Export it

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/export-dark.png">
    <img src="docs/images/export-light.png" alt="The export window with a preview of the subtitles" width="620">
  </picture>
</p>

Text, Markdown, Word, web page, PDF, SRT, WebVTT, CSV, JSON and Avid, or a project that you can open on another Mac.

There is more: watched folders, live captions, Shortcuts, Obsidian, a command-line tool and an MCP server for AI agents. [See everything it does](docs/features.md).

## Models

New installations start with three choices:

| | Languages | Word errors in Spanish | One hour of audio | Download |
|---|---:|---:|---:|---:|
| **Fast** | 25 | 3.2% | 16 s | 632 MB |
| **Quality** | 14 | 2.8% | 43 s | 510 MB |
| **Best quality** | 14 | 2.1% | 2 min 20 s | 4.3 GB |

Measured on an M4 Pro with 24 GB. The errors come from sentences read aloud, and real conversations have more. Quality and Best quality need macOS 15 or later.

Two more models, which you download when you need them, cover other languages: Whisper hears 99, and Omnilingual more than 1,600. To tell the speakers apart, the app downloads another one of 203 MB the first time. [All the models and how they were measured](docs/models.md).

## Privacy

- Transcription, speakers, summaries and translation run on your Mac. There are no accounts, ads or telemetry.
- The app uses the network to download models and tools, to open the links you paste, and once a day to look for updates.
- Two things can send text out, and both are off until you allow them: an Ollama model that works in the cloud, and an AI agent that you connect to your history.
- The app can remember the voices of the people you name, if you turn it on. They are saved only on this Mac. Ask people first.
- **Microphone** is for recording and dictation, **Screen Recording** for the sound of the Mac, **Accessibility** to write the dictated text, and **Calendar** to name meetings.

## Questions

<details>
<summary><strong>Does it work without the Internet?</strong></summary>

Yes, once the model is downloaded. Links, new models and updates need a connection.

</details>

<details>
<summary><strong>Does it work on a Mac with Intel?</strong></summary>

No. It needs Apple Silicon.

</details>

<details>
<summary><strong>Why does it ask for FFmpeg or yt-dlp?</strong></summary>

They are optional. FFmpeg is for `.mkv`, `.webm` and `.ogg` files and some audio filters, and yt-dlp is for links. With [Homebrew](https://brew.sh), the app can install FFmpeg for you, and it gives you the command for yt-dlp.

</details>

<details>
<summary><strong>Where is my data, and how do I uninstall it?</strong></summary>

Everything is in `~/Library/Application Support`, in the folders `TranscriptorNative` (your history and its audio), `Transcriptor` (models, recordings and logs) and `FluidAudio` (models, which other apps may share).

To uninstall it, quit the app and move it to the Trash. Delete those folders only if you no longer want your transcripts.

</details>

<details>
<summary><strong>Something does not work</strong></summary>

[Open an issue](https://github.com/alexbernaldo/TranscriptorX/issues/new/choose) with your version of macOS, the model and the steps. The **Help** menu exports the logs. Read them before you share them, because they can include file names.

</details>

## Documentation

- [Everything it does](docs/features.md), with the keyboard shortcuts
- [Models and measurements](docs/models.md)
- [How it works inside](docs/architecture.md)
- [Changelog](CHANGELOG.md)

## Build and contribute

You need Xcode and the [GitHub CLI](https://cli.github.com), signed in, to download one of the tools. The signing certificate is yours: create a self-signed one called `Transcriptor X Code Signing`, or build without signing as here.

```bash
git clone https://github.com/alexbernaldo/TranscriptorX.git
cd TranscriptorX
bash scripts/fetch_binaries.sh

xcodebuild -project TranscriptorNative.xcodeproj -scheme TranscriptorNative \
  -configuration Release -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO build
```

Issues and pull requests are welcome in English or Spanish. Read [`CONTRIBUTING.md`](CONTRIBUTING.md) first (in Spanish).

## License

Transcriptor X is open source under the [Apache License 2.0](LICENSE).

It is built on [FluidAudio](https://github.com/FluidInference/FluidAudio), [whisper.cpp](https://github.com/ggml-org/whisper.cpp), [DeepFilterNet](https://github.com/Rikorose/DeepFilterNet), [Demucs](https://github.com/adefossez/demucs) and [Sparkle](https://github.com/sparkle-project/Sparkle), and its dictation is inspired by [Handy](https://github.com/cjpais/Handy). Their licenses and those of the models are in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md). The weights of HTDemucs, which isolates the voice, were first offered for research only and are now published as MIT: check them before commercial use.
