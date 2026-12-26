# Medidas de las voces

Con estos pasos se deciden los límites de `VoiceMatcher.swift`: cuánto tienen que
parecerse dos voces para proponer un nombre.

1. `sh ami.sh` baja 34 reuniones de AMI (CC-BY-4.0), en las que las mismas personas
   hablan varios días, a `~/Library/Caches/txvoz`: `near` (micrófonos en la cabeza),
   `far` (uno en la mesa) y `reference` (quién habla y cuándo).
2. La prueba `VoiceBenchTests` separa las voces con la app y escribe cómo suena cada una:

   ```sh
   export TEST_RUNNER_TX_VOICES=~/Library/Caches/txvoz/near   # después, far
   export TEST_RUNNER_TX_OUTPUT=/tmp/near.jsonl
   xcodebuild test … -only-testing:TranscriptorNativeTests/VoiceBenchTests/testHearsTheVoicesOfEveryRecording
   ```

3. `python3 voices.py ~/Library/Caches/txvoz/reference near=/tmp/near.jsonl far=/tmp/far.jsonl`
   compara las voces y cuenta los nombres bien puestos, mal puestos y que faltan.
