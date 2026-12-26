import SQLite3
import XCTest
@testable import TranscriptorNative

final class HistorySearchTests: XCTestCase {
    private var directory: URL!
    private var database: TranscriptionDatabase!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = TranscriptionDatabase(storageDirectory: directory)
    }

    override func tearDownWithError() throws {
        database = nil
        try FileManager.default.removeItem(at: directory)
    }

    private func document(_ title: String, _ sentences: [String]) -> Transcription {
        Transcription(title: title, text: sentences.joined(separator: " "), duration: Double(sentences.count) * 10, segments: sentences.enumerated().map {
            TranscriptionSegment(startTime: Double($0) * 10, endTime: Double($0) * 10 + 9, text: $1)
        })
    }

    func testThePassagesHaveTheWholeTextAndItsMoments() {
        let long = document("a", (0..<60).map { "Esta es la frase número \($0) de la reunión." })
        let passages = Passage.all(of: long)
        XCTAssertGreaterThan(passages.count, 2)
        XCTAssertEqual(passages.map(\.text).joined(separator: " "), long.text)
        XCTAssertEqual(passages.first?.time, 0)
        XCTAssertEqual(passages.map(\.time), passages.map(\.time).sorted())
    }

    func testFollowsTheChangesOfTheHistory() async throws {
        let search = PassageSearch(database: database)
        var one = document("Compras", ["Hay que comprar tomates y cebollas."])
        let two = document("Obra", ["El fontanero viene el martes."])
        [one, two].forEach { database.upsert($0) }
        try await search.update()
        XCTAssertEqual(database.passages().count, 2)
        XCTAssertEqual(database.documentsToIndex(model: TextEmbedder.isDownloaded ? TextEmbedder.model : ""), [])

        one.text = "Hay que comprar pan."
        one.segments?[0].text = one.text
        database.upsert(one)
        try await search.update()
        XCTAssertEqual(database.passages().filter { $0.document == one.id }.map(\.text), ["Hay que comprar pan."])
        // Recently Deleted is not part of the history, and what is deleted leaves nothing.
        database.setDeleted(id: two.id, at: Date())
        XCTAssertEqual(database.passages().map(\.document), [one.id])
        database.removeForever(id: one.id)
        XCTAssertEqual(database.passages(), [])
    }

    func testTheWordsThatFewHaveCountMore() {
        let id = UUID()
        let texts = ["La reunión del presupuesto", "La reunión con el fontanero", "La reunión de siempre", "Nada que ver"]
        let passages = texts.enumerated().map { Passage(document: id, time: Double($0), text: $1) }
        XCTAssertEqual(PassageRanking.best(1, for: "¿Cuándo fue la reunión del fontanero?", vector: nil, in: passages).map(\.time), [1])
        XCTAssertEqual(PassageRanking.best(1, for: "obra del garaje", vector: nil, in: passages, titles: [id: "Garaje"]).map(\.time), [0], "the title counts too")
        XCTAssertEqual(PassageRanking.best(3, for: "xyzw", vector: nil, in: passages), [])
    }

    func testOnlyTheCitationsThatAreTrueStay() {
        let found = ["El servidor cuesta 300 euros.", "Marta viene el lunes."].enumerated().map {
            PassageSearch.Found(passage: Passage(document: UUID(), time: Double($0), text: $1), title: "a", createdAt: Date(), duration: 10)
        }
        let answer = HistoryAnswer.checked("Marta viene el lunes [2]. El servidor cuesta 300 euros [1, 7]. Cuesta 500 euros [1].", with: found)
        XCTAssertEqual(answer?.text, "Marta viene el lunes [1]. El servidor cuesta 300 euros [2]. Cuesta 500 euros.")
        XCTAssertEqual(answer?.sources.map(\.passage.time), [1, 0])
        XCTAssertNil(HistoryAnswer.checked("El servidor es caro.", with: found), "it says nothing of where")
        XCTAssertNil(HistoryAnswer.checked("NONE", with: found))
    }

    func testACopyHasNoVoices() throws {
        database.upsert(document("a", ["b"]))
        database.save(VoicePrint(document: UUID(), speaker: 0, name: "Marta", seconds: 9, vector: [1, 0]), model: "a")
        database = nil
        try runSQL("PRAGMA user_version = 4;")
        database = TranscriptionDatabase(storageDirectory: directory)
        XCTAssertEqual(database.voicePrints(model: "a").count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.contains(".tmp") }, [])
        let copy = directory.appendingPathComponent("copy")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: directory.appendingPathComponent("transcriptions-v4.backup.sqlite"), to: copy.appendingPathComponent("transcriptions.sqlite"))
        let restored = TranscriptionDatabase(storageDirectory: copy)
        XCTAssertEqual(restored.items().count, 1)
        XCTAssertEqual(restored.voicePrints(model: "a"), [])
    }

    private func runSQL(_ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(directory.appendingPathComponent("transcriptions.sqlite").path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
    }

    /// With the real model: questions with other words and in another language. `TX_MEANING=<report>`, and `TX_HISTORY` for a copy of a history.
    func testMeasuresTheMeaning() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let output = environment["TX_MEANING"] else { throw XCTSkip("needs TX_MEANING") }
        try await TextEmbedder.shared.download { _ in }
        let texts = [
            "El servidor de la universidad se cae cada vez que lanzamos el entrenamiento, hay que pedir más memoria.",
            "Marta se casa en junio y quiere que vayamos todos a Sevilla.", "Para la tortilla hay que freír las patatas a fuego lento.",
            "The landlord raised the rent and we have to move out before March.", "Le duele la rodilla desde que volvió a correr, irá al fisio.",
            "El precio de la luz ha subido y la factura de este mes son ciento veinte euros.", "We lost the match in the last minute because of a penalty.",
            "Hay que entregar la memoria del proyecto antes del día veinte.", "El perro no puede comer chocolate, es tóxico.",
            "Der Zug nach Berlin fährt um acht Uhr ab.",
        ]
        let questions = [
            ("¿Por qué fallan los trabajos en el clúster?", 0), ("¿Cuándo es la boda?", 1), ("receta con huevo y patata", 2), ("¿Por qué tienen que cambiar de piso?", 3),
            ("lesión haciendo deporte", 4), ("how much is the electricity bill?", 5), ("¿Cómo acabó el partido?", 6), ("deadline of the assignment", 7),
            ("what is dangerous for my pet?", 8), ("¿A qué hora sale el tren?", 9),
        ]
        var lines: [String] = [], vectors: [[Float]] = []
        for text in texts { vectors.append(try await TextEmbedder.shared.vector(of: text, for: .passage(title: ""))) }
        var right = 0, words = 0, wrongScores: [Float] = [], rightScores: [Float] = []
        let passages = texts.enumerated().map { Passage(document: UUID(), time: Double($0), text: $1, vector: vectors[$0]) }
        for (question, expected) in questions {
            let vector = try await TextEmbedder.shared.vector(of: question, for: .question)
            let scores = vectors.map { HeardVoice.likeness(vector, $0) }
            if scores.firstIndex(of: scores.max()!) == expected { right += 1 }
            if PassageRanking.best(1, for: question, vector: nil, in: passages).first?.time == Double(expected) { words += 1 }
            for (index, score) in scores.enumerated() { if index == expected { rightScores.append(score) } else { wrongScores.append(score) } }
        }
        lines.append("meaning \(right)/10, words \(words)/10; right from \(rightScores.min()!), wrong up to \(wrongScores.max()!), median \(wrongScores.sorted()[wrongScores.count / 2])")
        if let folder = environment["TX_HISTORY"] {
            let history = TranscriptionDatabase(storageDirectory: URL(fileURLWithPath: folder)), search = PassageSearch(database: history)
            var start = Date()
            try await search.update()
            lines.append("\(history.items().count) documents, \(history.passages().count) passages in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
            for question in ["¿Qué tareas quedaron pendientes?", "what is the main topic of the class?", "¿Cuánto cuesta?", "receta de paella valenciana"] {
                start = Date()
                let found = try await search.find(question)
                let seconds = Date().timeIntervalSince(start)
                let answer = AppleFoundationClient.isReady && !found.isEmpty ? try? await HistoryAnswer.write(question, from: found, with: AppleFoundationClient()) : nil
                lines.append("\(question): \(found.count) found in \(Int(seconds * 1000)) ms, answer \(answer.map { "\($0.text.count) letters, \($0.sources.count) sources" } ?? "none") in \(Int(Date().timeIntervalSince(start))) s")
            }
        }
        try lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
    }
}
