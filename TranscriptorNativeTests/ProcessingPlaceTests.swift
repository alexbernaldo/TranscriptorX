import XCTest
@testable import TranscriptorNative

final class ProcessingPlaceTests: XCTestCase {
    override func tearDown() {
        UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
    }

    private func use(_ preferences: [String: Any]) {
        UserDefaults.standard.setVolatileDomain(preferences, forName: UserDefaults.argumentDomain)
    }

    private func models(_ json: String) throws -> [OllamaModel] {
        try JSONDecoder().decode([OllamaModel].self, from: Data(json.utf8))
    }

    func testOllamaSaysWhichModelsWorkInTheCloud() throws {
        let models = try models("""
            [{"name": "qwen3.5:9b", "size": 6594474711},
             {"name": "gpt-oss:120b-cloud", "remote_model": "gpt-oss:120b", "remote_host": "https://ollama.com:443"},
             {"name": "kimi-k2:cloud"}, {"name": "cloudy:7b", "remote_host": ""}]
            """)
        XCTAssertEqual(models.map(\.place), [.thisMac, .cloud(host: "ollama.com"), .cloud(host: "ollama.com"), .thisMac])
        XCTAssertEqual(AISummaryService.firstChoice(of: models)?.name, "qwen3.5:9b")
        XCTAssertNil(AISummaryService.firstChoice(of: Array(models[1...2])))
        XCTAssertEqual(AISummaryService.firstChoice(of: try self.models("[{\"name\": \"x:1b\"}, {\"name\": \"phi3:mini\"}]"))?.name, "phi3:mini")
    }

    func testNothingGoesToTheCloudWithoutPermission() async {
        use([CloudPermission.key: ["other:cloud"]])
        XCTAssertTrue(CloudPermission.isAllowed("other:cloud"))
        let client = OllamaClient(model: "gpt-oss:120b-cloud", place: .cloud(host: "ollama.com"))
        do {
            _ = try await client.chat(system: "", user: "secret", temperature: 0)
            XCTFail("it was sent")
        } catch AIError.cloudNotAllowed(let model) {
            XCTAssertEqual(model, "gpt-oss:120b-cloud")
        } catch {
            XCTFail("\(error)")
        }
    }

    func testTheNoticeOfAMeetingTellsTheTruth() {
        XCTAssertTrue(MeetingNoticeMenu.text(in: "es", ai: .thisMac).contains("no se sube a ningún servicio"))
        XCTAssertTrue(MeetingNoticeMenu.text(in: "en", ai: .thisMac).contains("is not uploaded to any service"))
        for language in ["es", "en"] {
            let text = MeetingNoticeMenu.text(in: language, ai: .cloud(host: "ollama.com"))
            XCTAssertTrue(text.contains("ollama.com"))
            XCTAssertFalse(text.contains("ningún servicio") || text.contains("any service"))
        }
    }

    func testThePlaceIsSaidInBothLanguages() {
        use(["app_ui_language": "es"])
        XCTAssertEqual(ProcessingPlace.thisMac.text, "en este Mac")
        XCTAssertEqual(ProcessingPlace.cloud(host: "ollama.com").text, "en la nube (ollama.com)")
        use(["app_ui_language": "en"])
        XCTAssertEqual(ProcessingPlace.thisMac.text, "on this Mac")
        XCTAssertEqual(AIModel(name: "a:cloud", place: .cloud(host: "ollama.com")).title, "a:cloud · in the cloud")
    }
}
