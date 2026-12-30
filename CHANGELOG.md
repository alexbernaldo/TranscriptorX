# Changelog

Todas las novedades relevantes de Transcriptor X se registran en este fichero.

El formato sigue [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/) y
el proyecto usa [versionado semántico](https://semver.org/lang/es/).

## [No publicado]

## [5.3.0] - 2026-12-30

### Added

- **Qwen 3.5, an AI that you can download.** It summarizes, takes notes and answers on your Mac, without internet. In six test meetings it gets 87 of 110 points right, and Apple Intelligence 64. The app offers it in the first launch and the first time that you write in a chat, and it is in Settings › AI. It takes 6.5 GB on disk and about 8 GB of memory while it works, and needs a Mac with 16 GB or more. Apple Intelligence is still the default.
- The download of Qwen can be paused, and goes on from where it stopped if the network is cut or the app closes.
- Qwen never works at the same time as a transcription, and does not begin anything while you record or dictate. The app says what it is waiting for.

### Changed

- The other models that the app downloads by itself, and Omnilingual, also go on from where the download stopped.

### Fixed

- The notes no longer lose points that are said with other words than the recording. In six test meetings, Apple Intelligence gets 64 of 110 right, instead of 52.
- The title, the summary and the tags are written in the language of the document. The summary keeps to what is said, and to the last version of what is corrected.
- The chat knows who speaks also when the whole transcript fits.
- The capsule of dictation goes away also when the screen turns off at that moment. It could stay drawn.
- A dictation that sounds like a request, such as «write a poem», is written as you said it.

## [5.2.0] - 2026-12-27

### Added

- **Who is who.** One panel with each voice, a button to hear it and a field for the name. It proposes the guests of the calendar event and the names that are said. «Search for Ana in the history» finds everything where she speaks.
- Say how many people speak, before transcribing or later. «People missing or left over» separates the voices again and keeps the names.
- Correct the speaker of a sentence, and the app offers to correct the ones that sound the same.
- The first time that you name someone, it offers to recognise that voice in other recordings.
- The summary and the notes go in the exports to text, Markdown, Word, web page and PDF.
- A task without an owner asks «Who?», with the people of the meeting.
- The speakers appear with the live text while you record.
- Pause a recording. When you stop, the document has the text that was written while you recorded, at once and as it was.
- «Improve transcription», in the document of a recording, hears it again with more detail. You can write its context, let the app detect the speakers or say how many there are, and choose a preset. The button goes away once it is done.
- «Undo improvement», in its place, brings back the text of before with its changes, until you quit the app.
- Each moment that you mark has its star in the text while you record, and in the document its minute and what was being said. A click takes you to the exact sentence, underlined in orange for half a second.
- Change the microphone while you record.
- Record the sound of one app, and mark a moment while you record (⇧⌘M).
- «Text size», in Settings › General, changes the whole app. The dropdowns and tabs of macOS keep theirs.
- A search in Settings that takes you to the option.
- A sample meeting with three people and its summary, to look around without a file.
- Two example shortcuts, for Slack and for Notion.
- The app names the speakers with what is said: who introduces themselves («I'm Ana») and who is called by name before answering. It works in Spanish and English, tells which names it has set, shows the sentence behind each one and removes them in one click. Meetings recorded with the app now separate the voices of the others. It can be turned off in Settings › Transcription.
- «Always summarize when done», off by default, in Settings › AI and in the AI tab.

- The recording panel moves by dragging it and remembers its place. It can be hidden while you record, brought back from the menu bar, or turned off in Settings › Recording.

### Changed

- A new model tells who speaks, with up to eight people. In 11 test meetings it makes fewer mistakes in ten. The first time it downloads 203 MB.
- The notice of a call appears only when an app is using the microphone for it, and not when Zoom or Teams just opens.
- The history shows who speaks in each recording.
- Fewer borders, labels and repeated texts, and the same distances on every screen.
- Home shows only where to start. The language, the model and the options appear when there is a file, and the ones that few people change are under «More options».
- One «Summary» tab instead of two places for it: a general summary, or a template that looks for decisions, tasks and the like with the minute of each one.
- Settings goes from twelve sections to nine, with what few people need folded.
- While recording, your notes take the page and the live text goes beside them.
- The name of a speaker is changed with a click on it, and the Speakers tab shows a menu to rename or merge.
- «Clean» and «Verbatim» are in the Format menu, and the title of a document is no longer written twice.
- Translation asks first for the language to translate to. Details keeps the technical data folded.
- The assistant ends with three ways to start: a file, a meeting or dictation.
- «Ask your history» starts with some questions. It offers the model of meanings when an answer is not clear.

### Fixed

- In a meeting, the app takes the loudspeakers out of your microphone by itself, because it knows what the Mac plays. The echo cancellation of macOS turned down your voice when others spoke at the same time, and words were lost.
- The live text of a meeting hears you and the others apart, so nobody covers the other when both speak at once.
- A meeting tells apart several people at each side, also while it is recorded. Before, everyone at your microphone was «Me» and, in the live text, one person of the call was «Others». When several share your microphone, nobody is «Me» until you name them.
- The number of speakers that you choose counts both sides of a meeting. If fewer are found, the app looks again for the ones that are missing.
- The two tracks of a meeting are saved without skipping any sound when the Mac is busy, with your microphone as it was heard.
- Meetings record your microphone. With the echo cancellation of macOS its sound was lost, and only the Mac was heard. The same could happen in any mode with a microphone of several channels.
- If the microphone changes format while you record, as AirPods do in a call, the recording goes on. If only silence arrives, the app opens it again, and says so only while it lasts.
- With the lid closed, macOS turns off the microphone of a MacBook. The app uses the headphones or the USB microphone that you have, and says it when there is no other.
- The text that is written while you record no longer loses what is said while its model loads.
- Recordings start sooner: the microphone is already open in the menu, and nobody waits for the sound of the Mac or for the echo cancellation, which join a moment later.
- The level bars show the last moments of the sound, with any microphone.
- The options of «Record» answer at once: looking for the open apps and the permissions no longer stops the window.
- The list of microphones does not stop the app, changes when you connect or disconnect one, and remembers the one that you choose. Recording no longer changes the microphone of the system.
- The first download says how much of the model has arrived, and not «0 MB of 0 MB».
- The second time that the app opens it does not ask about updates: it looks for them once a day, as the assistant says.
- `tx` downloads the model that is missing and says how it goes. Before, it waited without a word.
- The menu of «Record» always opens at the right of the button. Before, it moved with each option.
- The apps that can be recorded are the open ones, and the list changes when you open or close one. Before, it had apps without any window.
- The menu of apps shows the icon of each one, in a meeting and with only the sound of the Mac.
- In the simple mode, `tx`, Shortcuts and the watched folders use the model that you have chosen, and do not ask for another one.
- The summary shows its headings, lists and bold text, and not their marks.
- The notice that a transcription is ready no longer covers the player, and does not appear when that document is open.
- An error when recording says what to check.
- «Increase contrast» also makes lines and secondary text stronger, and «Reduce motion» also stops the rows of the sidebar.

## [5.0.2] - 2026-12-26

### Fixed

- The notes of a meeting leave out greetings, the list of topics and short answers, put each point in its section and say who does each task. A chat with nothing to note gives no notes. Each note leads to its own sentence, and not to the one beside it.

## [5.0.1] - 2026-12-26

### Fixed

- The text follows the audio from the first sentence. When the document had to scroll, the sentence of before stayed marked until the next one began.

## [5.0.0] - 2026-12-26

### Added

- Meeting Mode: Real-time dual-source recording (system audio via ScreenCaptureKit + microphone via AVAudioEngine) with 16 kHz mono master clock, voice processing / echo cancellation, ducking, and automatic "Me" speaker labeling based on mic dominance.
- In meetings, your voice and the sound of the Mac are recorded and transcribed apart, so nothing is lost when people speak at once: with voices that overlap for 4 seconds, Fast writes 94% of the words instead of 66%. What you say is always labelled "Me", even without speaker identification, and the echo of the loudspeakers is removed. The separate audio is deleted when the text is ready.
- Per-segment translation: Persistent translations per segment, interactive Original / Translated / Bilingual toggle in the document editor, and localized export in the translated language with automatic filename suffix.
- Text cleanup & hallucination filter: More than 90 phrases that Whisper invents are ignored, in 16 languages, with any marks, and so are the sounds that it describes, consecutive deduplication, global regex text replacements, and a new Settings › Text section with JSON import/export and in-document Undoable cleanup.
- Transcription anomaly detection: finds speech left without text, long empty parts and phrases repeated in a loop, also inside a sentence, with an in-document callout banner recommending re-transcription.
- Spoken punctuation for dictation: Comprehensive Spanish and English punctuation recognition ("punto", "coma", "nueva línea", etc.) with contextual spacing and phrase protection ("en punto", "a punto de").
- Dictation history: Atomic JSON history store with configurable retention policies (ephemeral, 1h, 1d, 1w, 1m) and menu bar access.
- Optional local AI dictation polish: Formatting and cleanup powered by local LLMs with length ratio safeguards and fallback to raw text.
- Natural paragraph breaks: Smart paragraph generation based on speaker turns, silence gaps (>=3s), and turn length thresholds for reading and exports.
- YouTube subtitles: the ones that people wrote, or else the automatic ones of the video, with their times. They are fetched with yt-dlp, and without subtitles the audio is transcribed on the Mac.
- Watched folders stability: Debounced file watcher (2s) that verifies complete file download/write via atomic FileHandle before enqueuing.
- Configurable model retention in RAM: 5 retention policies (immediately, 5m, 10m, 30m, never) with an active transcription lock preventing premature unloading in the background.
- `tx bench`: Measures time per phase, memory, and speech left without text for one file, using the same pipeline as the app. `scripts/acceptance.sh` runs it on a fixed set of audio.
- Cohere Transcribe 2.0 models, on the Neural Engine and in 14 languages: Quality (Nano, 0.5 GB) and Best quality (4.3 GB). They write clean text, without fillers, or verbatim text, and read audio without ffmpeg. macOS 15 or later.
- Second listen: speech left without text is transcribed again, and the document says where something is still missing.
- Clean or verbatim text, also with the Fast models. A document can show both versions; the second one is created from the saved audio.
- Doubtful words have a dotted underline, with "Next Doubtful Word" in the menu (Fast and Whisper models).
- Vocabulary for files and dictation, with every engine except Live, in Settings › Text.
- "Transcribe Again With…" in the Transcription menu.
- "Keep dictation ready" in Settings › Dictation: the dictation model stays loaded (about 640 MB with Fast). "Free Now" still unloads it.
- Context for each audio: a button next to each file, and in links, to say what it is about and the names in it. Whisper reads the whole text; the Fast models use its names and terms, which are shown as you write. The document keeps it, and it is used again if you transcribe it with another model.
- Turn map: the track of the player shows who speaks and when, the silences, the favorites, and the speech left without text. Point at it to read the speaker and the time, and click to go there.
- Export shows a preview made with the real exporter, and text formats can be copied without creating a file.
- "Format" in the document: hide the timestamps to read the text as one paragraph (or one for each turn when there are speakers), split it into paragraphs, and change the size of the text. "Copy" takes the whole text as it is shown.
- "Go to Gap" and "Repeat with Another Model" in the notice of speech left without text.
- Time left in the jobs that can be measured.
- More than 1,600 languages. "Language" has a list with a search field, and "More languages" (Omnilingual ASR, by Meta, 2 GB) transcribes the ones that Whisper does not know, and 33 that it knows much worse, such as Hindi, Georgian or Hebrew. It writes without punctuation, so the text is cut at the pauses. If the chosen model does not hear the language, the app uses another one that does, and says so.
- "Detect" knows 107 languages with every model, before transcribing: a recording in Hindi no longer goes through a model that does not hear it. Its model (40 MB) is downloaded the first time.
- Arabic, Hebrew and other languages are read from right to left in the document, in PDF, in Word and in HTML.
- Each screen says where the work is done, with the same line: "Transcription: on this Mac". If you choose an Ollama model that works in the cloud, the app says so and sends it nothing until you allow that model.
- A notice ready to paste in the chat of a meeting, in Spanish or English, to say that it is being recorded.
- The vocabulary learns from your corrections: when you fix a name or a term, or name a speaker, the app asks whether to save it. After a dictation it also notices the words you fix where the text was pasted; it never reads password fields, and it can be turned off in Settings › Text.
- Voices you know: when someone you named in a recording speaks in another one, the app suggests their name and waits for your answer. It is off until you turn it on in Settings › Transcription › Voices. Only the voices of the people you name are saved, on this Mac and never in what you export, and you can delete each one. It needs no other model. The history moves to a new format and keeps a copy of the previous one.
- Dictation styles for each app: Message, Email, Notes, Code or Literal. The AI only adds signs and lines, and the words are always the ones you said. If it takes more than a second, the text is pasted as you said it. It is off until you turn it on in Settings › Dictation.
- Notes: write while you record, and the AI takes the decisions, the tasks and the open questions, with what you wrote as a guide. Each note leads to the moment where it is said, and a note that the text does not say is left out. There are templates for meetings, classes and interviews, and you can make your own.
- Ask your History (⇧⌘J): a question about all your recordings, in any language, with an answer that cites each document and its minute. The search by meaning needs a model of 585 MB, and without it the words are searched. Everything happens on the Mac, unless you choose an AI in the cloud and allow it.
- Notes in Obsidian or any other folder, as Markdown with properties: by hand, or each time a transcription ends. A shortcut of the Shortcuts app can also run then, and there are two new actions: "Get last transcription" and "Search in the history".
- Edit by voice: select a text in any app, press the dictation shortcut with ⇧ and say what to do with it. If the AI does not answer, the text stays as it was. It is off until you turn it on.
- `tx mcp`: an agent such as Claude can search and read your history, and never change it. It is off until you turn it on in Settings › Automation, which warns that an agent in the cloud receives the text that it reads.
- The rules that cut sentences and paragraphs and the spoken punctuation are new. Phrases such as "a short period of time" or "por otro punto" are no longer taken as commands, a paragraph ends where the speaker stops, "etc." and "p. m." do not always end a sentence, and a question after a comma keeps its small letter.
- Simple and Advanced modes in Settings › Models. Simple shows three models: Fast (Parakeet Ultra), Quality (Cohere Transcribe 2.0 Nano) and Best quality (Cohere Transcribe 2.0). New installations start in Simple, and updates stay in Advanced.
- The first launch asks for the language, with English chosen. The permission requests, the Shortcuts actions, `tx` and every error are now in Spanish and English.
- A sample conversation in the first launch, for those with no file at hand. It is made on the Mac with two system voices.
- `distil-large-v3` model: Fast, high-accuracy English Whisper model hosted on Hugging Face.

### Changed

- The project is now open source under the Apache License 2.0. Versions up to 4.1.0 keep PolyForm Noncommercial 1.0.0.
- The history opens at once, however long it is: the list no longer reads the documents. With 200 meetings of 75 minutes it took 4 s, and searching them goes from 5.7 to 1.8 s.
- The first time, the history is updated to a new format. A copy is kept next to it as `transcriptions-v2.backup.sqlite`.
- Playing a 3-hour document uses about 10% of a core instead of 39%, and scrolling it takes half the time per frame.
- Recording uses about 5% of a core for the interface instead of 61% (96% in a meeting), and dictation about 15% instead of 42%: the level and the clock no longer redraw the window, the menus and the menu bar.
- While a file is transcribed, the interface uses about 20% of a core instead of 57%, and the animations that wait for something are moved by the system.
- Settings, the export sheet and the model lists open without reading the folders of the models each time: Settings › Models takes about 95 ms instead of 180, and Dictation 125 instead of 208.
- Holding an arrow key in the history opens only the last document, and not all the ones on the way.
- Edits are saved in order, and several in a row are saved once. They are always written when the document or the app closes.
- Whisper runs inside the app (whisper.cpp 1.9.6): the model is loaded once and stays ready, and cancelling takes effect in under a second. whisper.cpp no longer has to be installed.
- Whisper hears only the speech, in blocks of up to 30 seconds, instead of inventing text in the silences. "Speech detection" is now on by default and can still be turned off.
- Speakers are identified while the text is written, and neighbouring moments with the same voice are analysed once: a 92-minute meeting with speakers takes 24 s with Fast, against 37 s before, with the same speaker for every word.
- Cancelling a job stops its model, filters and downloads at once, with every engine.
- Links are transcribed from the audio of the site, without converting it to MP3. The saved copy of webm, ogg and mkv files is M4A, which the app can play.
- FFmpeg is optional: only for mkv, webm and ogg files and the audio filters.
- "Polish with AI" uses the AI chosen in Settings, and not the first one that answers.
- FluidAudio updated to 0.18.8, with recovered speech at the end of files and speaker clustering fixes.
- Dictation in Automatic uses the Fast models instead of Whisper Turbo and reads the audio without other programs: a median of 57 ms to transcribe clips of 3 to 10 seconds. Turbo is still used to translate and for languages that Fast does not cover.
- Automatic uses Fast (Parakeet Ultra) when it is downloaded: 2.7% word errors on Spanish FLEURS, against 3.8% for Fast v3.
- "Suppress fillers" is now "Suppress non-speech sounds", which is what it does.
- The Lecture and Podcast presets use Automatic and no longer send an English prompt.
- Noise reduction and volume levelling warn that they can make the text worse.
- The app now follows the macOS appearance. To keep it dark, choose Dark in Settings › Behavior.
- New colors: neutral grays, and orange only for the main action and for what plays, moves forward or records. Selected rows, favorites and links are no longer orange, and speakers have new colors. All text has a contrast of at least 4.5:1 in both appearances.
- On macOS 26 or later, what floats over other apps or the text is system glass.
- Home has one drop zone and one row for each option, with what it does. Each option has the same name in Home and in Settings.
- The document has a shorter header, and no feature is lost in short windows. A job uses the same column as the document that it becomes.
- Settings has its 12 sections in three groups, native forms, and a window that can be made taller. Speech detection is only in Transcription.
- Settings › Models shows measured accuracy and speed instead of dots, the size in the download button, and an error if a model cannot be deleted.
- First launch in three steps instead of four, and the first one asks for the language. FFmpeg and yt-dlp are asked for only when a file or a link needs them.
- The opening animation lasts 0.4 s instead of 0.9 s, never covers the window, and is skipped when a document is restored.
- Speakers without a name are exported in the language of the app ("Hablante 1") instead of always "Speaker 1".
- Export sheets updated with dedicated translated language selectors and paragraph breaks toggle.
- Recording popover redesigned with Meeting mode controls, device selectors, level meters, and clear permission notices.
- Document editor upgraded with bilingual segment layouts, word-level audio synchronization, and anomaly action buttons.

- Fast Plus is now Fast, and the previous Fast is Fast v3. Detailed is Quality, Detailed Plus is Best quality, and Maximum accuracy is Universal, which is the one for 99 languages. The saved choices do not change.
- The app writes no emoji: exports have the name of each detail (date, duration, language and model) instead, and the AI texts are cleaned.
- With Apple Intelligence on, the AI tab uses it until you choose another one.
- Documents from links have the title of the page.

### Fixed

- "Reduce noise" is built for macOS 14 or later. It was built for macOS 26, and could fail in the earlier ones.
- The licenses of the software inside the app come with it, in Settings › Models › Model Licenses.
- PDF exports have every page, with dark text on white. Only the first page was saved, on a black background.
- A `.transcriptor` project opens with its audio, also on another Mac, and asks before replacing a document that is already in the history.
- "Delete Permanently" also deletes the audio in less common formats (AIFF, CAF, M4V, Opus and others) and the original of a recording.
- The history search finds words that are not finished.
- A failed job that is removed no longer comes back as "Recoverable".
- Exports name the model that wrote the document, instead of "auto".
- The Cohere models no longer write the same words twice where two parts of a recording meet: it happened about four times in 80 minutes.
- The title of a document can be read in the smallest window.
- The names of the sections of Settings are no longer cut.
- The columns of a CSV are in the language of the app.
- The translation tab does not start aimed at the language of the document.
- Words that Whisper stretches over a silence go back to where someone speaks: a recording with 40 seconds of silence no longer starts with a sentence that lasts 50. The speech hidden under them is found and transcribed.
- A click on the text no longer draws a box around it. The only orange outline is the one of the text that is being edited.
- The menu bar no longer rebuilds its menus with each change of the document or the recording, which could keep a whole core busy and the app without an answer.
- After the first dictation, the app no longer uses about 17% of a core while idle: the hidden capsule went on moving its bars.
- "Free Now" no longer stops the job that uses the model: it is freed when the job ends.
- Live text follows the last words, and stops when you scroll up to read.
- In windows under 600 pt high, the notice of speech left without text, Clean/Verbatim and the translation view no longer disappear.
- Translated text and text without times follow the text size of Settings.
- "Copied" is only shown when something was copied, and it goes back to "Copy".
- Errors are never hidden behind other notices.
- Voice isolation works again and no longer needs Python: it runs on the GPU, about 25 times faster than real time. With loud music, it lowers the word errors of Fast from 9.1% to 4.9% on Spanish FLEURS. Its model (421 MB) is downloaded the first time and can be deleted in Settings › Models.
- Noise reduction works again: its result was never found, and the original audio was used without saying so. Each filter now starts from the original audio in the format it needs.
- In a meeting, a short remark no longer takes the mark off the person who goes on speaking.
- A recording cut by a crash is recovered with its audio. It came back empty, because the file did not say how long it was.
- A recording that fails or is cancelled can be tried again without losing which voice is yours.
- If a filter fails, a notice says that the original audio was used.
- The temporary files of each job are deleted when it ends, fails or is cancelled, and older leftovers when the app opens.
- Whisper no longer gets stuck repeating a sentence and losing what follows: `large-v3` goes from 75.6% to 2.4% word errors on 30 Spanish FLEURS sentences in one file.
- When the language of a recording is not clear, it is no longer taken as English. It is decided from three parts of the recording instead of its first 30 seconds.
- The list of phrases Whisper invents no longer deletes real speech transcribed with other engines.
- An AI title, summary or tags no longer rewrite the whole history, which could undo an edit made meanwhile.

### Removed

- `whisper-cli` and its build with Homebrew.
- The Python program for voice isolation, with PyTorch, that was inside the app.
- Removed unused Cohere engine kind and deprecated maxChunkSeconds.

## [4.1.0] - 2026-10-18

### Added

- Model catalogue: models are downloaded on demand from Settings, and a picker chooses which model each job, recording or dictation uses. Each entry shows its name, task and whether it is in use.
- Parakeet engine alongside Whisper, with speaker identification and a memory manager that keeps long recordings from filling RAM.
- Nemotron Streaming for live transcription: the Live view and a floating panel show the text as you speak.
- Live subtitles for system audio recording, available as soon as it starts.
- New CLI with `--plain` output, a `model=` link parameter and license handling; the shortcuts run the same functions through App Intents.
- `tx-eval` evaluation tool and its report under `docs/`.
- Dictation picks the model itself, shows download progress and gains a model selector.

### Changed

- Automatic now resolves the model for jobs, recordings, dictation and shortcuts, and it is the factory default. Nothing is downloaded implicitly.
- A missing model is downloaded when a function needs it, and "Manage models…" is removed from where it only duplicated Settings.
- The Record button always opens its options first.
- The Dock icon follows the window: with "Hide from Dock" on, the icon is shown while a window is open.

### Fixed

- An empty audio file is reported as such instead of failing quietly.
- FFmpeg runs quietly and its errors are reported without banner noise.

## [4.0.2] - 2026-10-12

### Fixed

- Closing the window no longer quits the app when "Keep running when the window closes" is on and a utility that quits windowless apps (such as Swift Quit) is installed. Those quit requests are ignored and logged; ⌘Q, Quit, the Dock, other apps, logging out and updates still quit as usual.

## [4.0.1] - 2026-10-12

### Changed

- Record is a single button: the first time it asks for the source; afterwards it is changed in Settings › Recording or with right-click › "Recording Sources…".

### Fixed

- The app tells the quits you ask for (⌘Q, Quit, the Dock, another app, logging out, updates) apart from the ones it sends itself while living in the menu bar, and logs which app asked for each quit.

## [4.0] - 2026-10-11

### Added

- Dictation inspired by Handy: configurable shortcut with Automatic, Hold and Press modes; Esc or ✕ cancel, even while transcribing; animated capsule that follows your voice; paste through the clipboard and restore it, type directly or copy only; send with Return or ⌘Return; its own microphone, model and language; custom words; filler-word removal; sounds and speaker muting.
- "Hide from Dock": the app can live only in the menu bar.
- Home options as always-visible icons, each with an ⓘ that explains it, and a Settings button in the toolbar.
- Menu bar: dictate, finish, cancel and copy the last dictation.
- Speaker identification benchmark (`Tools/DiarizationBench`) and a raw-turns diagnostic mode.

### Changed

- Home and Settings › Language share one configuration, synced both ways.
- Automatic language detection by default, presets included.
- Record lives only in the centre of Home; "+" is a plain button.
- The app is signed with a stable identity so macOS keeps its permissions across versions.

### Fixed

- With "Skip silences", word timestamps were shifted from the audio: speakers were assigned wrongly (47% of words right, now 99.8%) and playback highlighting drifted.
- Microphone and calendar access were silently denied because their hardened-runtime entitlements were missing.
- Internal links to Settings did not open the window on macOS 14 and later.

## [3.0] - 2026-10-11

Rediseño completo de la interfaz según `Transcriptor-X-especificacion-diseno.md`.

### Cambiado

- Requiere **macOS 14 (Sonoma)** o posterior (antes macOS 13), por la diarización.
- La aplicación se llama **Transcriptor X** en el Dock, el menú, Finder y el DMG
  (antes TranscriptorNative / TranscriptorX). El identificador de paquete y la
  carpeta de datos no cambian, así que el historial se conserva.
- Ventana única con historial y cola en la misma lista, área de trabajo e
  inspector (Hablantes, IA, Traducción, Detalles); apariencia oscura por defecto.
- Editor por segmentos con modos Lectura y Edición, dividir en el cursor por
  tiempo de palabra, unir, ajustar tiempos, buscar y reemplazar y deshacer.
- Ajustes en once secciones, asistente de primer arranque en cuatro pasos y menú
  de barra nativo.
- Ningún permiso se pide al arrancar: micrófono, calendario y accesibilidad solo
  cuando se usan.

### Añadido

- **Identificar hablantes** que funciona con cualquier modelo e idioma: diarización
  local con FluidAudio (pyannote community-1, WeSpeaker y VBx en Core ML), con
  modelos abiertos. Los segmentos se dividen por palabra donde cambia
  el hablante. El modelo (~21 MB) se descarga de Hugging Face la primera vez.
- Prioridad en la cola, espera de modelo, reencolar tras cancelar y trabajos de
  enlace dentro de la cola.
- Chat local con la transcripción (dura la sesión) y selector de proveedor de IA.
- Icono nuevo (Icon Composer) e icono de documento `.transcriptor`.
- Target de pruebas unitarias `TranscriptorNativeTests`.
- `scripts/make_background.swift`: dibuja el fondo del DMG con SF Symbols y la
  tipografía del sistema (flecha nítida a 2x y texto de instalación en español
  e inglés).
- `scripts/build_dmg.py`: empaquetado del DMG "drag to install" con fondo,
  tamaño de ventana y posición de los iconos aplicados por el propio Finder,
  de la misma forma que create-dmg e install4j.

## [2.0] - 2026-09-29

Primera publicación pública del proyecto.

### Añadido

- Transcripción de audio grabado con el micrófono o capturado del audio del
  sistema.
- Importación de ficheros de audio locales para transcribir.
- Transcripción a partir de una URL (YouTube), sin intervención manual.
- Motor de audio local: separación de voces con **Demucs** y reducción de ruido
  con **DeepFilterNet**, empaquetados dentro de la aplicación.
- Integración con **whisper.cpp** y modelos GGML descargados en el primer uso.
- Gestión de modelos, cola de trabajos y recuperación de sesiones interrumpidas.
- Exportación de las transcripciones a distintos formatos.
- Interfaz en español e inglés a partir de un único catálogo de localización
  (`Localizable.xcstrings`).
- Imagen de disco de instalación (`.dmg`) y binarios del motor de audio
  publicados como assets del Release.
- `scripts/fetch_binaries.sh` para obtener los binarios del motor de audio al
  clonar el repositorio.
- `scripts/check_localization.py`, comprobación de que toda clave usada en el
  código existe en el catálogo y tiene versión española e inglesa.

### Cambiado

- Identificador de paquete: `io.github.alexbernaldo.transcriptorx`.
- La licencia del proyecto pasa a ser **PolyForm Noncommercial 1.0.0**: uso
  personal libre, uso comercial prohibido.
- Avisos de licencia de terceros añadidos (`THIRD_PARTY_NOTICES.md` y `licenses/`).

### Notas

- La aplicación se distribuye sin firmar. En otros Mac, ábrela con clic derecho
  → *Abrir*, o ejecuta `xattr -dr com.apple.quarantine /ruta/a/TranscriptorX.app`.
- Compilada para Apple Silicon (`arm64`), requiere macOS 13 o superior.

[No publicado]: https://github.com/alexbernaldo/TranscriptorX/compare/v5.2.0...HEAD
[5.2.0]: https://github.com/alexbernaldo/TranscriptorX/compare/v5.0.2...v5.2.0
[5.0.2]: https://github.com/alexbernaldo/TranscriptorX/compare/v5.0.1...v5.0.2
[5.0.1]: https://github.com/alexbernaldo/TranscriptorX/compare/v5.0.0...v5.0.1
[5.0.0]: https://github.com/alexbernaldo/TranscriptorX/compare/v4.1.0...v5.0.0
[4.1.0]: https://github.com/alexbernaldo/TranscriptorX/compare/v4.0.2...v4.1.0
[4.0.2]: https://github.com/alexbernaldo/TranscriptorX/compare/v4.0.1...v4.0.2
[4.0.1]: https://github.com/alexbernaldo/TranscriptorX/compare/v4.0...v4.0.1
[4.0]: https://github.com/alexbernaldo/TranscriptorX/compare/v3.0...v4.0
[3.0]: https://github.com/alexbernaldo/TranscriptorX/releases/tag/v3.0
[2.0]: https://github.com/alexbernaldo/TranscriptorX/releases/tag/v2.0
