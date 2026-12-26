# AudioEngine

Los dos filtros de audio que se pueden usar antes de transcribir. Los llama
`Services/AudioPreprocessor.swift`; si uno falla, el trabajo sigue con el audio
original y lo avisa.

## Aislar la voz

- `VoiceIsolator.swift` separa la voz de la música con HTDemucs en Core ML, en la
  GPU. Trabaja por ventanas de 10 s que se mezclan, así que la memoria no depende
  de la duración del archivo.
- `VoiceIsolationModel.swift` descarga el modelo (421 MB) la primera vez que se
  usa, comprueba su SHA-256 y lo guarda compilado en
  `~/Library/Application Support/Transcriptor/voice-isolation`.

El modelo se usa en FP32: la variante FP16 devuelve otro tipo de datos.

## Reducir el ruido

- `DeepFilterBridge.swift` ejecuta `lib/deep-filter`, de
  [DeepFilterNet](https://github.com/Rikorose/DeepFilterNet). No se guarda en git;
  se descarga con `bash scripts/fetch_binaries.sh`.
