import XCTest
@testable import TranscriptorNative

/// Finding an option of Ajustes, and the text that grows with it.
@MainActor
final class SettingsSearchTests: XCTestCase {
    func testFindsByTheNameAndByOtherWords() {
        XCTAssertEqual(SettingsEntry.find(TXL.t("settings.appearance", "Apariencia")).first?.title, TXL.t("settings.appearance", "Apariencia"))
        XCTAssertTrue(SettingsEntry.find("notion").contains { $0.section == .automation })
        XCTAssertTrue(SettingsEntry.find("zoom").contains { $0.title == TXL.t("settings.meetings", "Avisar cuando empieza una llamada") })
        XCTAssertTrue(SettingsEntry.find("xyzzy").isEmpty)
        XCTAssertTrue(SettingsEntry.find("  ").isEmpty)
    }

    func testEveryOptionIsThereOnce() {
        XCTAssertEqual(Set(SettingsEntry.all.map(\.id)).count, SettingsEntry.all.count)
        XCTAssertEqual(Set(SettingsEntry.all.map(\.section)), Set(SettingsSection.allCases))
    }

    /// What is not in the list cannot be found: the source of each section is read to see that nothing is missing.
    func testNoOptionIsMissing() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("TranscriptorNative/Workspace/Settings")
        let list = try String(contentsOf: folder.appendingPathComponent("SettingsSearch.swift"), encoding: .utf8)
        // Rows that only appear inside another option.
        let inside: Set<String> = [
            "settings.captions.delay", "settings.dictation.volume", "settings.ai.status", "ai.model", "settings.text.replace.wholeWords",
            "settings.text.replace.caseSensitive", "settings.text.dialogs.removeLeadingDash", "notes.folder.automatic", "settings.vadSensitivity",
            "settings.vadSilence", "settings.temperature", "settings.whisperNote", "settings.reset", "models.adv.technicalNames", "models.adv.experimental",
            "automation.shortcuts.text", "models.adv.fastVersion", "models.adv.latency", "models.whisper.neuralEngine",
        ]
        let row = try NSRegularExpression(pattern: #"SettingsRow\(\s*label: TXL\.t\("([^"]+)""#)
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            for match in row.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                let key = String(source[try XCTUnwrap(Range(match.range(at: 1), in: source))])
                XCTAssertTrue(inside.contains(key) || list.contains("\"\(key)\""), "\(key) is not in SettingsEntry.all")
            }
        }
    }

    func testTheInterfaceGrowsWithTheText() {
        let scale = TX.Typography.scale
        defer { TX.Typography.scale = scale }
        TX.Typography.scale = TX.TranscriptSize.normal.scale
        XCTAssertEqual(TX.Typography.ui.size, 13)
        TX.Typography.scale = TX.TranscriptSize.extraLarge.scale
        XCTAssertGreaterThanOrEqual(TX.Typography.ui.size, 16)
        XCTAssertGreaterThan(TX.Typography.ui.lineHeight, TX.Typography.ui.size * 1.4)
    }

    func testAnExampleShortcutIsAWorkflow() throws {
        for example in ExampleShortcut.allCases {
            let data = try PropertyListSerialization.data(fromPropertyList: example.workflow, format: .binary, options: 0)
            let read = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            XCTAssertEqual((read["WFWorkflowActions"] as? [Any])?.count, 3)
            XCTAssertEqual((read["WFWorkflowImportQuestions"] as? [[String: Any]])?.first?["ActionIndex"] as? Int, 2)
        }
    }
}
