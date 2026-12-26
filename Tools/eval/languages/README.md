# Medidas por idioma

Con estos pasos se decide qué modelo usa la app en cada idioma (`spoken-languages.tsv`).

1. `python3 fleurs.py` baja 20 frases de prueba de cada uno de los 102 idiomas de
   FLEURS (CC-BY-4.0) a `~/Library/Caches/txlang/fleurs`.
2. La prueba `LanguageBenchTests` las transcribe con la app:

   ```sh
   export TEST_RUNNER_TX_FLEURS=~/Library/Caches/txlang/fleurs
   export TEST_RUNNER_TX_MODEL=omnilingual-asr   # después, large-v3
   export TEST_RUNNER_TX_OUTPUT=/tmp/omnilingual.json
   xcodebuild test … -only-testing:TranscriptorNativeTests/LanguageBenchTests
   ```

3. `python3 cer.py large-v3.json omnilingual.json --measures measures.json` cuenta
   las letras equivocadas de cada idioma. Whisper tarda mucho en los idiomas que
   conoce mal: con las 8 primeras frases de cada uno basta para decidir.
4. `python3 make_table.py ../../../TranscriptorNative/Resources/spoken-languages.tsv measures.json`
   escribe la tabla. Necesita `iso-639-3.tab` (SIL) y `lang_ids.py` (Omnilingual
   ASR) en la carpeta desde la que se ejecuta.
