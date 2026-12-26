import Foundation

public struct GlobalReplaceItem: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var original: String
    public var replacement: String

    public init(id: UUID = UUID(), original: String, replacement: String) {
        self.id = id
        self.original = original
        self.replacement = replacement
    }

    enum CodingKeys: String, CodingKey {
        case id
        case original
        case replacement
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let uuid = try? container.decode(UUID.self, forKey: .id) {
            self.id = uuid
        } else if let idStr = try? container.decode(String.self, forKey: .id), let uuid = UUID(uuidString: idStr) {
            self.id = uuid
        } else {
            self.id = UUID()
        }
        self.original = try container.decode(String.self, forKey: .original)
        self.replacement = try container.decode(String.self, forKey: .replacement)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(original, forKey: .original)
        try container.encode(replacement, forKey: .replacement)
    }
}

public enum TextCleanupPreferences {
    public static let keyEnabled = "cleanup.enabled"
    public static let enabledKey = keyEnabled
    public static let keyUserIgnored = "cleanup.ignored.user"
    public static let keyRejectedDefaults = "cleanup.ignored.rejectedDefaults"
    public static let keyReplacements = "cleanup.replacements"
    public static let keyCaseSensitive = "cleanup.replace.caseSensitive"
    public static let keyWholeWords = "cleanup.replace.wholeWords"
    public static let keyRemoveLeadingDash = "cleanup.removeLeadingDash"

    public static var store: UserDefaults = .standard

    public static var enabled: Bool {
        get { store.object(forKey: keyEnabled) == nil ? true : store.bool(forKey: keyEnabled) }
        set { store.set(newValue, forKey: keyEnabled) }
    }

    public static var isEnabled: Bool {
        get { enabled }
        set { enabled = newValue }
    }

    public static var userIgnored: [String] {
        get { store.stringArray(forKey: keyUserIgnored) ?? [] }
        set { store.set(newValue, forKey: keyUserIgnored) }
    }

    public static var rejectedDefaults: [String] {
        get { store.stringArray(forKey: keyRejectedDefaults) ?? [] }
        set { store.set(newValue, forKey: keyRejectedDefaults) }
    }

    public static var replacements: [GlobalReplaceItem] {
        get {
            guard let data = store.data(forKey: keyReplacements),
                  let items = try? JSONDecoder().decode([GlobalReplaceItem].self, from: data) else {
                return []
            }
            return items
        }
        set {
            let data = (try? JSONEncoder().encode(newValue)) ?? Data()
            store.set(data, forKey: keyReplacements)
        }
    }

    public static var caseSensitive: Bool {
        get { store.bool(forKey: keyCaseSensitive) }
        set { store.set(newValue, forKey: keyCaseSensitive) }
    }

    public static var isCaseSensitive: Bool {
        get { caseSensitive }
        set { caseSensitive = newValue }
    }

    public static var wholeWords: Bool {
        get { store.object(forKey: keyWholeWords) == nil ? true : store.bool(forKey: keyWholeWords) }
        set { store.set(newValue, forKey: keyWholeWords) }
    }

    public static var removeLeadingDash: Bool {
        get { store.object(forKey: keyRemoveLeadingDash) == nil ? true : store.bool(forKey: keyRemoveLeadingDash) }
        set { store.set(newValue, forKey: keyRemoveLeadingDash) }
    }

    /// What Whisper writes when nobody speaks. Chosen from «Whisper Hallucinations on Noise», by Sacha Arbonel (MIT License),
    /// and from what this app has seen. Phrases that people do say in a talk («thank you», «bye») are not here.
    public static let defaultIgnored: [String] = [
        // English
        "Thank you for watching.", "Thanks for watching.", "Thank you for watching, please subscribe.", "Thanks for watching, please subscribe.",
        "Please subscribe.", "Please subscribe to my channel.", "Like and subscribe.", "Don't forget to subscribe.",
        "Subtitles by the Amara.org community", "Subtitles by SteamTeamExtra", "Hello everyone, welcome to my channel.",
        // Spanish
        "Gracias por ver.", "Muchas gracias por ver.", "Gracias por ver el vídeo.", "Gracias por ver el video.",
        "Gracias por ver este video.", "Gracias por ver el vídeo, suscríbete al canal.", "Suscríbete.", "Suscríbete al canal.",
        "Suscríbete a mi canal.", "No olvides suscribirte.", "Dale like y suscríbete.", "Subtítulos realizados por la comunidad de Amara.org",
        "Subtítulos por la comunidad de Amara.org", "Subtitulado por la comunidad de Amara.org",
        // French
        "Merci d'avoir regardé.", "Merci d'avoir regardé cette vidéo.", "Abonnez-vous à ma chaîne.", "N'oubliez pas de vous abonner.",
        "Sous-titres réalisés par la communauté d'Amara.org", "Sous-titres réalisés para la communauté d'Amara.org",
        // German
        "Danke fürs Zuschauen.", "Danke fürs Ansehen.", "Bitte abonnieren.", "Untertitel der Amara.org-Community",
        "Untertitel im Auftrag des ZDF, 2021", "Untertitel von Stephanie Geiges",
        // Italian
        "Grazie per la visione.", "Iscriviti al canale.", "Sottotitoli creati dalla comunità Amara.org", "Sottotitoli e revisione a cura di QTSS",
        // Portuguese and Catalan
        "Obrigado por assistir.", "Obrigada por assistir.", "Inscreva-se no canal.", "Legendas pela comunidade Amara.org",
        "Transcrição e Legendas pela comunidade Amara.org", "Subtítols per la comunitat Amara.org",
        // Dutch, Polish, Swedish and Turkish
        "Bedankt voor het kijken.", "Ondertitels ingediend door de Amara.org gemeenschap", "Dziękuję za oglądanie.", "Dzięki za oglądanie.",
        "Napisy stworzone przez społeczność Amara.org", "Tack för att du tittade.", "Undertexter från Amara.org-gemenskapen", "Abone ol.",
        "Altyazı M.K.", "Çeviri ve Altyazı M.K.",
        // Russian and Arabic
        "Спасибо за просмотр.", "Продолжение следует.", "Субтитры сделал DimaTorzok", "Субтитры создавал DimaTorzok",
        "Субтитры добавил DimaTorzok", "Субтитры делал DimaTorzok", "Редактор субтитров А.Семкин", "ترجمة نانسي قنقر",
        // Chinese, Japanese and Korean
        "谢谢观看", "謝謝觀看", "字幕由Amara.org社区提供", "字幕由 Amara.org 社群提供",
        "请不吝点赞 订阅 转发 打赏支持明镜与点点栏目", "請不吝點贊訂閱轉發打賞支持明鏡與點點欄目", "ご視聴ありがとうございました", "チャンネル登録お願いします",
        "시청해주셔서 감사합니다", "시청해 주셔서 감사합니다", "구독 부탁드려요",
        // Sounds
        "♪",
        "♪♪",
        "[Music]", "(music)",
        "[Música]", "(música)", "[Applause]", "(applause)",
        "[Aplausos]", "(Aplausos)", "[Laughter]", "(laughter)",
        "[Risas]", "(Risas)", "[BLANK_AUDIO]", "[Silence]",
        "(silence)",
    ]

    public static var effectiveIgnored: [String] {
        let rejected = Set(rejectedDefaults.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        let filteredDefaults = defaultIgnored.filter {
            !rejected.contains($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        return filteredDefaults + userIgnored
    }

    private struct ExportItem: Encodable {
        let original: String
        let replacement: String
    }

    public static func exportReplacements(_ items: [GlobalReplaceItem]) throws -> Data {
        let exportItems = items.map { ExportItem(original: $0.original, replacement: $0.replacement) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(exportItems)
    }

    public static func importReplacements(_ data: Data) throws -> [GlobalReplaceItem] {
        let decoded = try JSONDecoder().decode([GlobalReplaceItem].self, from: data)
        var result: [GlobalReplaceItem] = []
        for item in decoded {
            guard !item.original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if let existingIndex = result.firstIndex(where: {
                $0.original.caseInsensitiveCompare(item.original) == .orderedSame
            }) {
                result[existingIndex] = item
            } else {
                result.append(item)
            }
        }
        return result
    }

    public static func registerDefaults() {
        store.register(defaults: [
            keyEnabled: true,
            keyUserIgnored: [String](),
            keyRejectedDefaults: [String](),
            keyReplacements: (try? JSONEncoder().encode([GlobalReplaceItem]())) ?? Data(),
            keyCaseSensitive: false,
            keyWholeWords: true,
            keyRemoveLeadingDash: true
        ])
    }
}
