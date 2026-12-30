# Everything Transcriptor X does

[Back to the README](../README.md)

## Bring in anything

| | |
|---|---|
| **Files** | `.mp3`, `.m4a`, `.wav`, `.flac`, `.aiff`, `.mp4`, `.mov` and more with nothing else installed; `.mkv`, `.webm` and `.ogg` with FFmpeg. Drag several at once, reorder them, and they queue up. |
| **Links** | Paste a YouTube (or other supported) URL. The subtitles of a YouTube video can be used as they are, with their times; otherwise the audio is downloaded with `yt-dlp` and transcribed locally, with real progress and clear, specific errors. The document takes the title of the page. |
| **Recording** | Microphone, Mac audio (Zoom, Teams, videos) via ScreenCaptureKit, or both together in **Meeting mode** (dual-source recording, its own echo cancellation with loudspeakers, and each side written and transcribed apart, so you and the others can speak at once). Pause it and change the microphone without stopping. At the end, the document has the text that was written while you recorded, and «Improve transcription» makes it again with more detail, with the number of speakers if you know it. You can undo it until you quit the app. Floating recording panel with live level meters, which you can move or hide. |
| **Meetings** | Notices when Zoom, Teams, Meet, FaceTime or another app starts a call, and offers to record. It can name the recording after the calendar event that is on, and propose its guests as names. Record the sound of one app only, or mark a moment to find it later with its minute. |
| **Watched folders** | Point it at a folder and new recordings are transcribed automatically with debounced write verification and optional automatic export. |

## Clean audio first

Each option is a row on the home screen, with one sentence that explains it:

- **Reduce noise.** DeepFilterNet for fans, traffic and echo, or Demucs, on the GPU, to separate voices from music. Its model (421 MB) is downloaded the first time.
- **Even out volume.** EBU R128 loudness normalisation, so quiet speakers come through.
- **Skip silences.** Silero voice activity detection, for Whisper: faster, and no invented sentences in the gaps.
- **Clean text & filter hallucinations.** More than 90 phrases that Whisper invents, and the sounds that it describes, are left out, consecutive deduplication, global regex text replacements, and in-document Undoable cleanup.
- **Who's speaking.** Separates the voices on your Mac, with up to eight people, or more if you say how many. You see them also while you record.
- **Translate to English.** Whisper writes the transcript straight in English.

Presets for **Lecture**, **Podcast** and **Interview** set the model and options in one click. The language is detected automatically by default, before transcribing, among 107.

## Edit like a pro

- Word-level timestamps: the current word is highlighted as the audio plays, and the view follows playback.
- Interactive segment translations: switch between Original, Translated, and Bilingual side-by-side views with full word sync.
- Transcription anomaly detection: flags speech left without text, long empty parts and loops, with direct re-transcription actions.
- Smart paragraph breaks: natural reading flow formed from speaker turns, silence pauses (>=3s), and length thresholds.
- Click to seek, play or pause from the keyboard, skip 5 seconds back or forward, change speed.
- Split at the cursor, merge segments, undo edits, restore the original text of a segment.
- Favourites with next/previous navigation, a "favourites only" view, find and replace across the document.
- Adjust timings, rename speakers and give each one a colour.

## Understand it with local AI

An inspector next to the document brings:

- **Speakers.** Who spoke and for how long. *Who is who* plays each voice and asks for its name. If a sentence has the wrong person, correct it and the ones that sound the same. If you turn on *Voices you know*, someone you named in one recording is suggested in the next ones. The app asks, and never puts the name by itself.
- **Notes.** Decisions, tasks with their person, and open questions, or your own template. What you write while you record guides them. Each note leads to the moment where it is said, and a note that the text does not say is left out. A task without a person asks who does it.
- **AI.** A suggested title, a summary, tags, and a chat with your transcript. Runs on Apple Foundation Models, Ollama, LM Studio or Qwen 3.5, which the app can download (6.5 GB, for Macs with 16 GB of memory or more), on your Mac. If you choose an Ollama model that works in the cloud, the app says so and sends it nothing until you allow it.
- **Translation.** Three engines: Apple's on-device Translation framework, Whisper, or your local language model. Persistent segment-based translations, bilingual view in the editor, and localized exports.
- **Details.** Duration, model, language, options used and file information.

## Find it later

A history with full-text search across every transcript (SQLite FTS5), also by the name of who speaks, grouped by date, with a "Recently Deleted" bin that keeps documents for the period you choose.

**Ask your History** (⇧⌘J) answers a question about all your recordings and cites each document with its minute. It searches by meaning, also across languages, with EmbeddingGemma 2 on your Mac (585 MB, optional). Without it, it searches the words.

## Take it anywhere

Eleven export formats from one shared document model: **Text**, **Markdown**, **Word**, **Web (HTML)**, **PDF**, **SubRip (SRT)**, **WebVTT**, **CSV**, **JSON**, **Avid (CMX3600 EDL)** for editors, and the **`.transcriptor` project** package that keeps text, audio and edits together and reopens with a double click, also on another Mac. PDFs have dark text on white, with the title and the number on every page. Each format has its own options: speakers, timestamps, grouping, milliseconds, favourites only, dedicated translated language selector, and smart paragraph breaks.

## Automate it

- **`tx` command-line tool:** `tx transcribe meeting.m4a --format srt --language es`, running through the app's own queue.
- **`transcriptorx://` URL scheme** to open the app or transcribe a link from scripts and Shortcuts.
- **Obsidian, or any folder.** A Markdown note with properties, by hand or each time a transcription ends. It never writes over another file.
- **Shortcuts.** Run one of yours when a transcription ends, start from the examples for Slack and Notion, or use the actions of the app: transcribe a file, get the last transcription, search in the history.
- **Agents, with `tx mcp`.** Claude and other MCP clients can list, search and read your history, and never change it. It is off until you turn it on in Settings › Automation. An agent that works in the cloud receives the text that it reads.

  ```bash
  claude mcp add transcriptor -- ~/.local/bin/tx mcp
  ```

- **On-screen captions** that follow a recording live.
- **Self-hosted updates** with Sparkle and a signed appcast. No telemetry.

## Always one click away

- A menu bar item with recording, queue, dictation and "copy last dictation".
- **Hide from Dock** so Transcriptor X lives only in the menu bar.
- Keep it running in the background when the window closes, so dictation, recordings and the queue stay available.
- Settings is one click away from the toolbar.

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

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌘N | New transcription |
| ⌘O | Open audio or video |
| ⇧⌘L | Transcribe from a link |
| ⌘. | Stop recording |
| ⇧⌘M | Mark the moment while you record |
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
