# Informe de Evaluación de Modelos ASR — Transcriptor X

> **Prueba técnica, sin valor para elegir modelo.** Este informe solo lista el catálogo y qué había
> descargado en el Mac de desarrollo. **No se transcribió ningún audio**: no hay WER, CER, RTF ni memoria medidos.
> Las escalas de Velocidad y Precisión (1–5) de la UI son orientativas.
> Para medir de verdad: `scripts/acceptance.sh <etiqueta>`, que guarda los resultados en `docs/bench/`.
> Turbo sigue siendo el modelo de fábrica del dictado.
>
> El estado «Descargado/Listo» de la tabla es el de la fecha del informe y no es fiable para Nemotron
> (la ruta de comprobación estaba mal; corregida después en `ModelStorageService`).

- **Fecha:** 2026-10-13T11:28:10Z
- **Plataforma:** macOS 27.0.1 (Apple Silicon · Neural Engine)
- **Entorno:** FluidAudio 0.17.7 + whisper.cpp

## 1. Resumen de Modelos y Compatibilidad

| Nombre UI | ID Técnico | Motor | Idiomas | Estado / Disponibilidad | Notas técnicas |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Rápido v3** | `parakeet-tdt-0.6b-v3` | Parakeet | 25 europeas (auto) | No descargado | Descarga disponible (~480 MB) |
| **Solo inglés** | `parakeet-tdt-0.6b-v2` | Parakeet | en | No descargado | Descarga disponible (~480 MB) |
| **Rápido** | `parakeet-ultra` | Parakeet | 25 europeas | No descargado | Descarga disponible (~595 MB) |
| **Calidad** | `cohere-transcribe-2.0-nano` | Cohere | 14 (macOS 15+) | Descarga | 510 MB |
| **Calidad máxima** | `cohere-transcribe-2.0` | Cohere | 14 (macOS 15+) | Descarga | 4,3 GB |
| **Mini** | `parakeet-redux` | Parakeet (Ternario 1.58-bit) | 25 europeas | No descargado | Descarga disponible (~178 MB). Oculto en Experimentales. |
| **En vivo** | `nemotron-streaming-multilingual-0.6b` | Nemotron | en, es, fr, it, pt, de, zh, ja | Listo | Streaming RNN-T por tramos (2240 ms por defecto) |
| **Express** | `tiny` | Whisper | Multilingüe (>99 idiomas) | No descargado | Disponible para descarga |
| **Ligero** | `base` | Whisper | Multilingüe (>99 idiomas) | Descargado (141 MB) | Listo para transcripción batch |
| **Estándar** | `small` | Whisper | Multilingüe (>99 idiomas) | No descargado | Disponible para descarga |
| **Preciso** | `medium` | Whisper | Multilingüe (>99 idiomas) | No descargado | Disponible para descarga |
| **Turbo** | `large-v3-turbo` | Whisper | Multilingüe (>99 idiomas) | No descargado | Disponible para descarga |
| **Universal** | `large-v3` | Whisper | Multilingüe (>99 idiomas) | Descargado (2952 MB) | Listo para transcripción batch |

## 2. Hallazgos clave sobre Parakeet Redux («Mini») y Parakeet Ultra («Rápido»)

1. **Parakeet Redux (Mini - `parakeet-redux`):**
   - **Arquitectura:** Red de pesos ternarios 1.58-bit (re-entrenamiento moondream sobre Parakeet).
   - **Tamaño:** ~178 MB en disco (el más liviano de los modelos neuronales).
   - **Requisito de SO:** Requiere **macOS 15 o superior**. En macOS 14 o anterior la inicialización de CoreML no soporta la cuantización ternaria nativa y la UI lo muestra desactivado con la indicación «Necesita macOS 15».
   - **Ubicación en UI:** Situado en el grupo **Experimentales**, visible únicamente cuando el usuario activa la casilla «Mostrar modelos experimentales».
   - **Recomendación para dictado:** No se establece como modelo de dictado por defecto (se mantiene **Turbo** como fábrica y sugerencia opcional de **Rápido** tras confirmación del usuario).

2. **Parakeet Ultra (Rápido - `parakeet-ultra`):**
   - **Arquitectura:** Post-entrenamiento de Parakeet v3 con encoder int8 de ~595 MB.
   - **Compatibilidad:** macOS 14+ y Apple Silicon.
   - **Ubicación en UI:** Es el modelo **Rápido** del modo simple; disponible para transcripción por lotes de archivos y dictado.

3. **Nemotron Streaming Multilingüe (`nemotron-streaming-multilingual-0.6b`):**
   - **Modo:** Streaming continuo RNN-T por tramos (560 ms, 1120 ms, 2240 ms; 2240 ms recomendado por rendimiento/WER).
   - **Idiomas admitidos:** 8 idiomas (`en, es, fr, it, pt, de, zh, ja` y modo `auto`).
   - **Comportamiento en UI:** Para idiomas fuera de los 8 admitidos (ej. coreano, ruso), el selector de subtítulos en pantalla se desactiva con el mensaje «No disponible en este idioma».

4. **Gestión elástica de memoria (`ModelMemoryManager`):**
   - Los modelos Parakeet y Nemotron se descargan automáticamente tras **5 minutos de inactividad** o **60 segundos con la app en segundo plano**.
   - El botón «Liberar ahora» en Ajustes › Modelos permite purgar la memoria inmediatamente.

## 3. Medidas de la app

Ajustes › Modelos muestra estas cifras (`ModelMeasure`), medidas en un M4 Pro con 24 GB el 23 y el 25 de diciembre de 2026.

| Modelo | Error en un archivo de 80 min | Media por frase | 1 h de reunión |
| :--- | :--- | :--- | :--- |
| Rápido (`parakeet-ultra`) | 3,23 % | 2,71 % | 16 s |
| Calidad (`cohere-transcribe-2.0-nano`) | 2,83 % | 3,15 % | 43 s |
| Calidad máxima (`cohere-transcribe-2.0`) | 2,14 % | 2,48 % | 140 s |
| Universal (`large-v3`) | 2,81 % | 2,40 % (30 frases) | 273 s |
| Rápido v3 (`parakeet-tdt-0.6b-v3`) | sin medir | 3,80 % | 16 s |
| Ligero (`base`) | sin medir | 9,08 % (30 frases) | 40 s |

- Archivo de 80 min: las 350 frases de FLEURS en español (`es_419`) unidas en un solo audio y transcritas con la app; el error se cuenta sobre todas las palabras (8.976). Es la cifra más cercana al uso real y la que decide los tres modelos del modo simple.
- Media por frase: cada frase por separado, con la herramienta de FluidAudio o whisper.cpp. No se puede comparar con la columna anterior.
- En conversaciones reales el error es mayor.
- 1 h de reunión: reunión de 92 min 39 s con hablantes; `large-v3`, sin hablantes. La primera carga de `cohere-transcribe-2.0` tarda unos 25 s más.
- `cohere-transcribe-2.0` ocupa 4,3 GB en disco y unos 4,7 GB de memoria mientras trabaja.
- Los demás modelos no se han medido y la app no muestra cifras para ellos.

## 4. Medidas por idioma

Letras equivocadas de cada 100 en frases leídas (FLEURS), transcritas con la app el 25 de diciembre de 2026, sin contar signos, mayúsculas ni espacios. Se comparan las 8 primeras frases de cada idioma; donde solo está «Más idiomas» (`omnilingual-asr`, 1B), son 20. Con tan pocas frases, una diferencia de dos o tres puntos no dice nada.

- La última columna es el modelo que usa la app en Automático, si está descargado. «Más idiomas» no escribe puntuación, así que solo sustituye a Universal (`large-v3`) cuando se equivoca al menos 5 puntos menos y como mucho en tres cuartas partes de las veces.
- En 33 de los idiomas que Rápido no conoce, «Más idiomas» se equivoca mucho menos que Universal. En árabe, japonés, chino o turco, por ejemplo, sigue Universal.
- Un error de más de 100 quiere decir que Universal inventa texto.
- En los demás idiomas de la lista nadie lo ha medido y la app lo dice.
- El detector de idioma (VoxLingua107), con las 20 frases seguidas de cada idioma: ninguno de los 25 idiomas de Rápido se toma por otro que no conoce, y 67 de los otros 77 se reconocen como ajenos. En el Neural Engine este modelo da resultados falsos, así que funciona en la CPU.

| Idioma | Universal | Más idiomas | Modelo que usa la app |
| :--- | ---: | ---: | :--- |
| Afrikaans (`af`) | 9,1 % | 3,1 % | Más idiomas |
| Amharic (`am`) | 126,3 % | 10,4 % | Más idiomas |
| Standard Arabic (`ar`) | 12,2 % | 7,6 % | Universal |
| Assamese (`as`) | 101,9 % | 12,2 % | Más idiomas |
| Asturian (`ast`) | — | 5,9 % | Más idiomas |
| Azerbaijani (`az`) | 3,7 % | 5,0 % | Universal |
| Belarusian (`be`) | 7,3 % | 2,3 % | Más idiomas |
| Bulgarian (`bg`) | 1,4 % | 3,3 % | Rápido |
| Bengali (`bn`) | 35,3 % | 7,0 % | Más idiomas |
| Bosnian (`bs`) | 4,4 % | 2,2 % | Universal |
| Catalan (`ca`) | 5,0 % | 8,7 % | Universal |
| Cebuano (`ceb`) | — | 10,8 % | Más idiomas |
| Central Kurdish (`ckb`) | — | 9,2 % | Más idiomas |
| Czech (`cs`) | 2,6 % | 6,8 % | Rápido |
| Welsh (`cy`) | 12,6 % | 10,4 % | Universal |
| Danish (`da`) | 2,9 % | 6,2 % | Rápido |
| German (`de`) | 0,4 % | 4,7 % | Rápido |
| Modern Greek (1453-) (`el`) | 5,1 % | 6,2 % | Rápido |
| English (`en`) | 9,4 % | 3,5 % | Rápido |
| Spanish (`es`) | 0,3 % | 1,0 % | Rápido |
| Standard Estonian (`et`) | 2,3 % | 3,7 % | Rápido |
| Persian (`fa`) | 7,2 % | 3,8 % | Universal |
| Fulah (`ff`) | — | 18,9 % | Más idiomas |
| Finnish (`fi`) | 0,4 % | 0,8 % | Rápido |
| Filipino (`fil`) | 4,2 % | 3,7 % | Universal |
| French (`fr`) | 5,5 % | 6,1 % | Rápido |
| Irish (`ga`) | — | 29,6 % | Más idiomas |
| Galician (`gl`) | 2,5 % | 3,5 % | Universal |
| Gujarati (`gu`) | 33,7 % | 11,0 % | Más idiomas |
| Hausa (`ha`) | 23,1 % | 15,4 % | Más idiomas |
| Hebrew (`he`) | 15,3 % | 9,5 % | Más idiomas |
| Hindi (`hi`) | 27,4 % | 5,0 % | Más idiomas |
| Croatian (`hr`) | 2,4 % | 2,7 % | Rápido |
| Hungarian (`hu`) | 3,4 % | 6,0 % | Rápido |
| Armenian (`hy`) | 19,2 % | 4,7 % | Más idiomas |
| Indonesian (`id`) | 10,4 % | 4,8 % | Más idiomas |
| Igbo (`ig`) | — | 18,2 % | Más idiomas |
| Icelandic (`is`) | 8,7 % | 6,9 % | Universal |
| Italian (`it`) | 0,4 % | 0,7 % | Rápido |
| Japanese (`ja`) | 10,9 % | 20,2 % | Universal |
| Javanese (`jv`) | 21,6 % | 8,2 % | Más idiomas |
| Georgian (`ka`) | 41,1 % | 4,7 % | Más idiomas |
| Kamba (Kenya) (`kam`) | — | 18,6 % | Más idiomas |
| Kabuverdianu (`kea`) | — | 5,4 % | Más idiomas |
| Kazakh (`kk`) | 5,0 % | 6,9 % | Universal |
| Khmer (`km`) | 103,3 % | 17,1 % | Más idiomas |
| Kannada (`kn`) | 35,1 % | 8,2 % | Más idiomas |
| Korean (`ko`) | 2,6 % | 9,2 % | Universal |
| Kirghiz (`ky`) | — | 4,2 % | Más idiomas |
| Luxembourgish (`lb`) | 35,7 % | 13,3 % | Más idiomas |
| Ganda (`lg`) | — | 12,9 % | Más idiomas |
| Lingala (`ln`) | 10,7 % | 5,8 % | Universal |
| Lao (`lo`) | 106,4 % | 64,6 % | Más idiomas |
| Lithuanian (`lt`) | 10,8 % | 5,0 % | Rápido |
| Luo (Kenya and Tanzania) (`luo`) | — | 26,3 % | Más idiomas |
| Latvian (`lv`) | 5,0 % | 5,6 % | Rápido |
| Maori (`mi`) | 11,7 % | 16,8 % | Universal |
| Macedonian (`mk`) | 13,2 % | 0,2 % | Más idiomas |
| Malayalam (`ml`) | 100,3 % | 7,8 % | Más idiomas |
| Mongolian (`mn`) | 30,9 % | 9,9 % | Más idiomas |
| Marathi (`mr`) | 32,4 % | 15,8 % | Más idiomas |
| Standard Malay (`ms`) | 2,8 % | 5,1 % | Universal |
| Maltese (`mt`) | 26,9 % | 6,0 % | Rápido |
| Burmese (`my`) | 108,7 % | 14,4 % | Más idiomas |
| Nepali (macrolanguage) (`ne`) | 34,3 % | 7,9 % | Más idiomas |
| Dutch (`nl`) | 1,5 % | 4,1 % | Rápido |
| Norwegian Bokmål (`no`) | 3,8 % | 3,3 % | Universal |
| Pedi (`nso`) | — | 12,0 % | Más idiomas |
| Chichewa (`ny`) | — | 8,1 % | Más idiomas |
| Occitan (post 1500) (`oc`) | 26,8 % | 18,8 % | Más idiomas |
| Oromo (`om`) | — | 24,2 % | Más idiomas |
| Odia (`or`) | — | 13,2 % | Más idiomas |
| Panjabi (`pa`) | 49,1 % | 7,5 % | Más idiomas |
| Polish (`pl`) | 2,9 % | 2,7 % | Rápido |
| Pushto (`ps`) | 48,8 % | 19,5 % | Más idiomas |
| Portuguese (`pt`) | 1,3 % | 3,9 % | Rápido |
| Romanian (`ro`) | 4,5 % | 4,2 % | Rápido |
| Russian (`ru`) | 0,3 % | 3,3 % | Rápido |
| Sindhi (`sd`) | 111,2 % | 12,7 % | Más idiomas |
| Slovak (`sk`) | 2,1 % | 3,5 % | Rápido |
| Slovenian (`sl`) | 5,0 % | 3,8 % | Rápido |
| Shona (`sn`) | 24,5 % | 7,3 % | Más idiomas |
| Somali (`so`) | 32,7 % | 14,4 % | Más idiomas |
| Serbian (`sr`) | 6,5 % | 5,3 % | Universal |
| Swedish (`sv`) | 5,4 % | 7,9 % | Rápido |
| Swahili (individual language) (`sw`) | 6,6 % | 3,6 % | Universal |
| Tamil (`ta`) | 31,0 % | 27,8 % | Universal |
| Telugu (`te`) | 60,3 % | 3,2 % | Más idiomas |
| Tajik (`tg`) | 22,2 % | 3,9 % | Más idiomas |
| Thai (`th`) | 12,7 % | 13,1 % | Universal |
| Turkish (`tr`) | 2,0 % | 3,4 % | Universal |
| Ukrainian (`uk`) | 2,9 % | 5,2 % | Rápido |
| Umbundu (`umb`) | — | 16,6 % | Más idiomas |
| Urdu (`ur`) | 15,5 % | 11,0 % | Universal |
| Uzbek (`uz`) | 36,1 % | 12,5 % | Más idiomas |
| Vietnamese (`vi`) | 4,4 % | 7,5 % | Universal |
| Wolof (`wo`) | — | 14,4 % | Más idiomas |
| Xhosa (`xh`) | — | 9,3 % | Más idiomas |
| Yoruba (`yo`) | 48,9 % | 28,4 % | Más idiomas |
| Yue Chinese (`yue`) | 4,9 % | 19,0 % | Universal |
| Mandarin Chinese (`zh`) | 8,0 % | 25,6 % | Universal |
| Zulu (`zu`) | — | 6,9 % | Más idiomas |

## 5. Voces entre grabaciones

La app reconoce a una persona en otra grabación con WeSpeaker, el modelo que ya usa para separar a los hablantes: no descarga nada más y funciona desde macOS 14. Medido el 25 de diciembre de 2026 con el código de la app en 33 reuniones de AMI, en las que 37 personas hablan varios días, con micrófonos en la cabeza y con uno en la mesa (`Tools/eval/voices`).

| | Parecido más bajo | Mediana | Parecido más alto |
| :--- | ---: | ---: | ---: |
| La misma persona en dos grabaciones (546 parejas) | 0,70 | 0,86 | — |
| Dos personas distintas (23.507 parejas) | — | 0,08 | 0,63 |

| Voz aprendida con | Buscada con | Nombres bien puestos | Mal puestos |
| :--- | :--- | ---: | ---: |
| Micrófono en la cabeza | Micrófono en la cabeza | 73 de 73 | 0 |
| Micrófono en la cabeza | Micrófono en la mesa | 81 de 81 | 0 |
| Micrófono en la mesa | Micrófono en la cabeza | 77 de 77 | 0 |
| Micrófono en la mesa | Micrófono en la mesa | 76 de 76 | 0 |

- El límite para proponer un nombre es 0,67, y tiene que parecerse 0,1 más a esa persona que a cualquier otra. El límite se ha elegido con estas mismas reuniones, así que en otras puede haber algún error: por eso la app siempre pregunta.
- Se quedan fuera las voces con menos de 10 segundos claros, sin nadie hablando a la vez, y las que mezclan a dos personas (menos del 85 % de los tramos se parecen entre sí). A esas personas la app no las guarda ni les propone nombre.
- ReDimNet2 B6 (29 MB, macOS 15) separa igual de bien con 20 segundos de voz o más, y mejor con 5. CAM++ separa peor. Comparados en 9 reuniones de AMI y en grabaciones propias.
- La reunión IB4002 no cuenta: su referencia tiene cambiadas a las cuatro personas. Lo confirma el tono de voz, que es de 190 Hz en un hombre y de 114 Hz en una mujer.
- AMI está en inglés. En español solo se ha comprobado con grabaciones propias, sin etiquetar quién es quién en todas ellas.
- Aprender o buscar las voces de una reunión de 8 personas y 90 minutos tarda unos 2 segundos en un M4 Pro.

### Nombres que se dicen

`SpokenNames.swift` pone nombre a quien se presenta («soy Ana») y a quien llaman por su nombre antes de que conteste. Medido el 26 de diciembre de 2026 con el texto y los hablantes anotados de 171 reuniones de AMI en inglés (`Tools/eval/names`):

- Pone 94 nombres. Revisados uno a uno, no se ve ninguno equivocado: quien sale en varias reuniones recibe siempre el mismo, salvo dos casos en los que el nombre está escrito de dos formas en la propia transcripción (Andre y Andrei, Frank y Freek).
- De quienes se presentan con su nombre se dejó sin poner a cinco.
- En el resto de los 682 participantes nadie dice el nombre, o se dice una vez y no basta. Se quedan como «Hablante 2».

Los límites se ajustaron con estas mismas reuniones. En español no hay una medida igual: está probado con conversaciones inventadas.

## 5 bis. Quién habla

Desde la 5.2, Nemotron 3 Diarization (203 MB, licencia OpenMDW 1.1) dice quién habla, con hasta ocho personas. Antes lo hacía pyannote, que se queda para cuando el usuario dice que hablan más de ocho y para comparar voces. Medido el 26 de diciembre de 2026 en 12 reuniones de AMI de cuatro personas, con el sonido de todos los micrófonos junto, y en dos mezclas hechas con 8 y 12 voces de AMI. La medida es la parte del tiempo hablado que se da a otra persona.

| Grabación | Antes | Ahora |
| :--- | ---: | ---: |
| IS1009a | 5,7 % | 8,7 % |
| TS3003a | 5,0 % | 2,7 % |
| EN2002a | 8,3 % | 3,6 % |
| ES2011a | 7,5 % | 2,1 % |
| IB4001 | 5,9 % | 2,3 % |
| ES2004c | 2,2 % | 1,7 % |
| IS1009b | 2,7 % | 1,2 % |
| TS3003b | 1,7 % | 1,0 % |
| EN2002b | 6,4 % | 3,0 % |
| IS1008a | 2,7 % | 0,9 % |
| TS3004a | 8,3 % | 4,8 % |
| Mezcla de 8 voces | 15,2 % | 2,4 % |
| Mezcla de 12 voces | 29,5 % | 15,6 % |

- Mejora en todas menos en IS1009a. Falta la duodécima, ES2004a: el programa de medir se cerró a mitad con el modo `offline`, que la app no usa.
- En la reunión real de Zoom de 92 minutos y ocho personas (`Tools/DiarizationBench`) encuentra a las ocho, y solo cambia de persona el 0,1 % del tiempo respecto al motor anterior.
- Con 12 voces encuentra ocho. Si el usuario dice que hablan doce, pyannote encuentra las doce y se equivoca en el 21,0 %.
- Pedir a pyannote un número exacto de personas empeora los grupos pequeños (TS3003a pasa del 5,0 % al 33,3 %). Por eso, con ocho o menos, la app une las voces más parecidas hasta llegar al número.
- Tarda más: una hora de audio, unos 22 segundos en un M4 Pro. Antes, unos 9.
- Las mezclas no tienen conversación de verdad: una reunión real de 8 a 12 personas puede dar otro resultado.
- Mientras se graba, el mismo modelo separa las voces del texto en directo. En una conversación de prueba de tres voces y ocho turnos acertó los ocho. El cambio de voz puede caer una o dos palabras antes o después, y se ajusta al final de la frase si está al lado.

## 6. Estilos de dictado, apuntes, preguntas y edición por voz

Medido el 26 de diciembre de 2026 en un M4 Pro con el modelo de Apple Intelligence y con una copia de un historial real de 26 documentos.

- **Estilos.** 15 textos: 12 salen con el estilo puesto y 3 se pegan tal cual, porque la IA obedeció al texto o le añadió algo. Ninguno cambia las palabras dichas. La mediana es de unos 0,6 s y a partir de 1 s se pega el original.
- **Editar por voz.** Las cuatro órdenes probadas (acortar, traducir, más formal y cambiar una fecha) dan el resultado pedido en 0,7 a 1 s. Son pocas: en textos largos puede fallar más.
- **Apuntes.** En 4 reuniones de 9.000 a 18.000 letras tarda de 11 a 32 s y deja de 10 a 12 apuntes en cada una. Todos tienen un sitio en el texto, porque los que no lo tienen se quitan. No se ha medido si falta algo importante: hacen falta apuntes hechos por personas.
- **Preguntar.** Con preguntas en otras palabras o en otro idioma, EmbeddingGemma 2 encuentra la frase correcta en 10 de 10, y la búsqueda por palabras en 1 de 10. Leer los 26 documentos la primera vez (989 fragmentos) tarda 53 s, y cada pregunta, unos 0,15 s más lo que tarde la IA en contestar.
- Con dos trabajos de IA a la vez, el modelo de Apple tarda de 5 a 16 s por respuesta.
