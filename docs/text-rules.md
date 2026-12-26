# Reglas de texto: de dónde sale cada una

El 26 de diciembre de 2026 se volvió a escribir el código que corta frases y párrafos, las órdenes de puntuación del dictado y la lista de frases que Whisper inventa. Las versiones anteriores venían del análisis de otra aplicación.

El código nuevo parte de las fuentes públicas de la tabla, de las pruebas y del uso que hace la app. No es una «sala limpia»: al buscar restos se vieron fragmentos del plan antiguo, con valores y reglas de espacios. Se mantienen algunos valores de entonces, como 3 frases por párrafo, 3 segundos de silencio, 15 palabras por segmento y 1,5 segundos de pausa. Después se comparó lo que responden las dos versiones.

| Regla | Archivo | Fuente |
| :--- | :--- | :--- |
| Final de frase | `SentenceBoundary.swift` | Unicode UAX #29, reglas SB6 a SB11, y la propiedad `Sentence_Terminal` |
| Abreviaturas | `SentenceBoundary.swift` | Unicode CLDR, `common/segments/es.xml` y `en.xml`, sin las que también son palabras comunes, y otras de uso corriente («núm.», «pág.») |
| Párrafos | `ParagraphBreaks.swift` | Diseño propio: turno, silencio y pausa más clara. Contexto: Retkowski y Waibel, 2025 (arXiv 2512.24517) |
| Órdenes en inglés | `SpokenPunctuation.swift` | Lista de dictado de Apple (support.apple.com/guide/mac-help/mh40695) |
| Órdenes en español | `SpokenPunctuation.swift` | Nombres de los signos en la ortografía de la RAE |
| Espacios entre palabras | `WordSentenceGrouping.swift` | Bloques de Unicode de las escrituras sin espacios |
| Frases inventadas | `TextCleanupPreferences.swift` | «Whisper Hallucinations on Noise» (MIT) y grabaciones propias. Contexto: Barański y otros, 2025 (arXiv 2501.11378) |
| Sonidos («[Music]», «(footsteps)») | `SegmentPostProcessor.swift` | Regla propia por su forma, sin lista |

## Avisos de texto perdido o repetido

`TranscriptionAnomalyDetector.swift` también se volvió a escribir. La versión anterior venía del mismo análisis y usaba límites de 5 y 10 minutos y del 80 % del audio.

| Aviso | Cuándo sale | De dónde viene el límite |
|---|---|---|
| Voz sin texto | Hay 2 segundos o más de voz sin palabras | Compara el texto con la voz que oye Silero |
| Parte vacía | 3 minutos sin texto, solo si no se comparó con la voz | La pausa más larga de 26 transcripciones propias dura 125 segundos |
| Poco texto | Menos de la mitad del audio, solo si no se comparó con la voz | Regla propia |
| Bucle | Una frase de hasta 15 palabras, 4 veces seguidas y con 12 palabras o más en total, o una palabra 8 veces | En esas transcripciones una persona repite una palabra hasta 6 veces y dos palabras hasta 5 |
| Frase repetida | La misma frase de 5 palabras o más aparece 3 veces | En esas transcripciones, las frases que se repiten lo hacen 2 veces |

La idea de buscar grupos de hasta 15 palabras repetidos seguidos, y de pedir más pruebas cuando la repetición puede ser real, está en CAST (arXiv 2611.31055).
