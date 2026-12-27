# Models and measurements

[Back to the README](../README.md)

Models are downloaded on demand from Settings › Models, which has two modes.

**Simple** shows three models. New installations start here, with Fast chosen:

| Level | Model | Word errors in Spanish | One hour of audio | Size | Languages |
|---|---|---:|---:|---:|---:|
| **Fast** | Parakeet Ultra | 3.2% | 16 s | 632 MB | 25 |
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

Speaker models (FluidAudio Core ML, CC-BY-4.0 and OpenMDW 1.1) download the first time you identify speakers.

## Who said what, measured

Speaker identification uses [FluidAudio](https://github.com/FluidInference/FluidAudio) on Core ML, then assigns a speaker to every word. Nemotron 3 Diarization (203 MB, OpenMDW 1.1) separates up to eight people. If you say that more people speak, the offline pipeline does it (pyannote community-1 segmentation, WeSpeaker embeddings, VBx clustering). The [measurements of both](models-eval-results.md) are in the evaluation results.

The offline pipeline was validated on a real 92-minute Zoom meeting with eight people, scored against Zoom's own per-participant transcript. A reproducible harness in [`Tools/DiarizationBench`](../Tools/DiarizationBench) runs FluidAudio and [speakrs](https://github.com/avencera/speakrs) on the same audio:

| Engine | Speakers found | Speaker confusion | Time for 92 min | Peak memory |
|---|---:|---:|---:|---:|
| **FluidAudio, offline pipeline** | 8 of 8 | 0.1% | 18 s | 1.0 GB |
| FluidAudio, high precision | 8 of 8 | 0.1% | 34 s | 1.2 GB |
| speakrs Core ML | 8 of 8 | 0.1% | 15 s | 3.2 GB |

On that meeting, **99.8% of the 13,524 transcript words carry the right speaker.**
