# Third-Party Notices

Transcriptor X distribuye o enlaza componentes de terceros. Este documento
recoge su atribución, y también va dentro de la app. Los textos de licencia
completos están junto a este fichero, en la carpeta indicada para cada componente cuando aplica.

## Componentes redistribuidos como `deep-filter`

`TranscriptorNative/AudioEngine/lib/deep-filter` es un ejecutable derivado de
**DeepFilterNet** (Rikorose).
- Compilado del código original, versión 0.5.6, sin cambios
  (`https://github.com/Rikorose/DeepFilterNet`), con `scripts/build_deep_filter.sh`.
- Licencia: MIT / Apache-2.0 (dual). Copyright: Hendrik Schröter
- Texto completo: ver `licenses/deepfilternet-LICENSE.txt`
- Las bibliotecas de Rust que incluye y sus licencias están en
  `licenses/deepfilternet-dependencies.txt`.
- El modelo DeepFilterNet3 va dentro del ejecutable, con la misma licencia.

## Kapitsa

`TranscriptorNative/Services/AI/lib/kapitsa` es **Kapitsa** 0.2.45, el programa que
ejecuta la IA que se puede descargar. Es el binario que publican sus autores
(`https://github.com/nace-ai/kapitsa`), sin cambios.
- Licencia: Apache 2.0
- Copyright: Nace AI
- Texto completo: ver `licenses/kapitsa-LICENSE.txt`
- Los componentes que incluye y sus licencias están en `licenses/kapitsa-dependencies.txt`.

## Modelo de detección de voz

`TranscriptorNative/Resources/silero-vad.mlmodelc` es **Silero VAD** v6.2.1
convertido a Core ML por FluidInference.
- Licencia: MIT
- Copyright: Silero Team
- Texto completo: ver `licenses/silero-vad-LICENSE.txt`

## whisper.cpp

La app incluye **whisper.cpp** 1.9.6 (con ggml) como `whisper.framework`, en la
compilación `b5907` que publican sus autores.
- Licencia: MIT
- Copyright: The ggml authors
- Texto completo: ver `licenses/whisper.cpp-LICENSE.txt`

## Sparkle

La app incluye **Sparkle** 2, que comprueba e instala las actualizaciones.
- Licencia: MIT, con componentes externos bajo licencias propias
- Copyright: Andy Matuschak, Elgato Systems, Kornel Lesiński, Mayur Pawashe y otros
- Texto completo: ver `licenses/sparkle-LICENSE.txt`

## Componentes descargados en tiempo de ejecución (no redistribuidos)

- **FFmpeg** — opcional; se instala con Homebrew si el usuario lo pide.
- **Modelos Whisper GGML** — descargados desde Hugging Face por la app.
- **yt-dlp** — opcional; se instala con Homebrew si el usuario lo pide.
- **Parakeet TDT 0.6B** v2 y v3 — modelos de NVIDIA, convertidos a Core ML por
  FluidInference. Licencia **CC-BY-4.0**.
- **Parakeet Ultra** y **Parakeet Redux** — modelos de moondream a partir de
  Parakeet TDT 0.6B v3 de NVIDIA, convertidos a Core ML por FluidInference.
  Licencia **CC-BY-4.0**.
- **Cohere Transcribe 2.0** y **2.0 Nano** — modelos de Cohere y Cohere Labs,
  convertidos a Core ML por FluidInference. Licencia **Apache 2.0**.
- **Omnilingual ASR** (CTC 1B v2 y CTC 300M) — modelos de Meta para más de 1.600
  idiomas. La app usa la conversión a Core ML de mahadegg en macOS 15 y la de
  aufklarer en macOS 14, y los descarga de Hugging Face la primera vez que hacen
  falta. Licencia **Apache 2.0**, también la lista de idiomas
  (`github.com/facebookresearch/omnilingual-asr`).
- **Qwen 3.5 9B** — modelo de Alibaba, opcional, en la versión de 4 bits de Nace AI
  y con una parte del original. La app lo descarga de Hugging Face si el usuario lo
  pide. Licencia **Apache 2.0**.
- **VoxLingua107 ECAPA** — modelo de SpeechBrain que reconoce el idioma hablado,
  convertido a Core ML por ronyfadel. La app lo descarga de Hugging Face la
  primera vez que detecta el idioma. Licencia **Apache 2.0**.
- **Nemotron Speech Streaming 0.6B** (inglés) y **Nemotron 3.5 ASR Streaming
  0.6B** (multilingüe) — modelos de NVIDIA, convertidos a Core ML por
  FluidInference. El inglés usa la **NVIDIA Open Model License**
  (`nvidia.com/en-us/agreements/enterprise-software/nvidia-open-model-license`) y
  el multilingüe, la **OpenMDW 1.1** (`openmdw.ai/license/1-1`).
- **Nemotron 3 Diarization** — modelo de NVIDIA que dice quién habla,
  convertido a Core ML por FluidInference. La app lo descarga de Hugging Face la
  primera vez que separa las voces. Licencia **OpenMDW 1.1** (`openmdw.ai/license/1-1`).
- **EmbeddingGemma 2** — modelo de Google para buscar por significado, convertido
  a Core ML por FluidInference. La app lo descarga de Hugging Face si el usuario
  lo pide. Licencia **Apache 2.0**.
- **HTDemucs** (Demucs v4) — modelo para aislar la voz, convertido a Core ML por
  dexxdean. La app lo descarga de `huggingface.co/dexxdean/htdemucs-coreml` la
  primera vez que se usa.
  - Copyright: Meta Platforms, Inc. and affiliates
  - Licencia del código: MIT. Texto completo: ver `licenses/demucs-LICENSE.txt`
  - **Nota sobre los pesos:** la conversión y la página de su autor
    (`huggingface.co/adefossez/HTDemucs`) los publican como MIT. Antes se
    ofrecían solo para investigación, y el autor no ha aclarado el cambio.
    Conviene confirmarlo con él antes de un uso comercial.

## Nombres de los idiomas

Los nombres de los idiomas que macOS no conoce, en
`TranscriptorNative/Resources/spoken-languages.tsv`, son los de referencia de la
norma ISO 639-3, de SIL International (`iso639-3.sil.org`), sin cambios.

## Nota sobre licencias de terceros

Este aviso se ofrece de buena fe para cumplir con las condiciones de
atribución. No constituye asesoramiento legal. Si eres autor de alguno de
estos proyectos y crees que la atribución es incorrecta o incompleta, abre un
issue en el repositorio.

## FluidAudio (identificación de hablantes)

- Paquete Swift `FluidInference/FluidAudio` 0.18.8, enlazado en la aplicación.
  Licencia **Apache 2.0** (Copyright FluidInference). Incluye código de
  fastcluster (BSD) y VBx (Apache 2.0). Textos completos: ver
  `licenses/fluidaudio-LICENSE.txt` y `licenses/fluidaudio-dependencies.txt`.
- Modelos Core ML de `FluidInference/speaker-diarization-coreml` (revisión
  fijada por FluidAudio), **no incluidos en la app**: se descargan de Hugging Face
  la primera vez que se identifican hablantes. Licencia **CC-BY-4.0**, derivados de
  pyannote `speaker-diarization-community-1`. Atribución: Plaquet y Bredin (2023,
  segmentación powerset), Wang et al. (2023, WeSpeaker), Landini et al. (2022, VBx).

## FluidUse (separador de palabras)

- `TranscriptorNative/Services/History/GemmaTokenizer.swift` deriva de
  [FluidUse](https://github.com/FluidInference/FluidUse) (Copyright FluidInference),
  licencia **Apache 2.0**, con otros nombres y sin acceso público. Texto
  completo: ver `licenses/fluiduse-LICENSE.txt`.

## Reglas de texto

- **Abreviaturas** de `SentenceBoundary.swift`: elegidas de los datos de segmentación
  de Unicode CLDR. Copyright © 1991-2026 Unicode, Inc. Licencia **Unicode License v3**.
  Texto completo: ver `licenses/unicode-LICENSE.txt`.
- **Frases que Whisper inventa** en `TextCleanupPreferences.swift`: elegidas de
  «Whisper Hallucinations on Noise», de Sacha Arbonel
  (`huggingface.co/datasets/sachaarbonel/whisper-hallucinations`), licencia **MIT**.
  Texto completo: ver `licenses/whisper-hallucinations-LICENSE.txt`.
- Las fuentes de cada regla están en `docs/text-rules.md`.

## Handy (inspiración del dictado)

- El comportamiento del dictado (modos del atajo, cápsula de grabación, pegado
  que restaura el portapapeles y lista de muletillas) se inspira en
  [Handy](https://github.com/cjpais/Handy), de CJ Pais, licencia **MIT**. No se
  incluye código de Handy; la implementación en Swift es propia.
