import Foundation

public struct SubtitleCue: Codable, Equatable, Sendable {
    public let start: Double
    public let duration: Double
    public let text: String

    public init(start: Double, duration: Double, text: String) {
        self.start = start
        self.duration = duration
        self.text = text
    }
}

public enum SubtitleCueBuilder {

    /// Decodifica entidades HTML y XML (soportando anidadas o doble-escapadas como `&amp;#39;`).
    public static func decodeHTMLEntities(_ text: String) -> String {
        var result = text
        for _ in 0..<3 {
            let prev = result
            result = result.replacingOccurrences(of: "&amp;", with: "&")
            result = result.replacingOccurrences(of: "&quot;", with: "\"")
            result = result.replacingOccurrences(of: "&apos;", with: "'")
            result = result.replacingOccurrences(of: "&lt;", with: "<")
            result = result.replacingOccurrences(of: "&gt;", with: ">")
            result = result.replacingOccurrences(of: "&nbsp;", with: " ")

            // Entidades numéricas decimales: &#39;, &#27;, etc.
            if let decimalRegex = try? NSRegularExpression(pattern: #"&#([0-9]+);"#, options: []) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                let matches = decimalRegex.matches(in: result, options: [], range: range)
                for match in matches.reversed() {
                    if let codeRange = Range(match.range(at: 1), in: result),
                       let code = UInt32(result[codeRange]),
                       let scalar = UnicodeScalar(code),
                       let matchRange = Range(match.range, in: result) {
                        result.replaceSubrange(matchRange, with: String(Character(scalar)))
                    }
                }
            }

            // Entidades numéricas hexadecimales: &#x27;, etc.
            if let hexRegex = try? NSRegularExpression(pattern: #"&#x([0-9a-fA-F]+);"#, options: []) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                let matches = hexRegex.matches(in: result, options: [], range: range)
                for match in matches.reversed() {
                    if let codeRange = Range(match.range(at: 1), in: result),
                       let code = UInt32(result[codeRange], radix: 16),
                       let scalar = UnicodeScalar(code),
                       let matchRange = Range(match.range, in: result) {
                        result.replaceSubrange(matchRange, with: String(Character(scalar)))
                    }
                }
            }

            if result == prev { break }
        }
        return result
    }

    /// Limpia el texto de un cue: decodifica entidades, convierte saltos de línea en espacios,
    /// colapsa espacios contiguos y recorta extremos.
    public static func cleanText(_ text: String) -> String {
        var cleaned = decodeHTMLEntities(text)
        cleaned = cleaned.replacingOccurrences(of: "\r\n", with: " ")
        cleaned = cleaned.replacingOccurrences(of: "\n", with: " ")
        cleaned = cleaned.replacingOccurrences(of: "\r", with: " ")
        if let whitespaceRegex = try? NSRegularExpression(pattern: #"\s+"#, options: []) {
            let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
            cleaned = whitespaceRegex.stringByReplacingMatches(in: cleaned, options: [], range: range, withTemplate: " ")
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Transforma una lista de cues en segmentos de transcripción con tiempos recortados.
    public static func segments(from cues: [SubtitleCue]) -> [TranscriptionSegment] {
        // Limpiar y descartar cues vacíos
        var cleanedCues: [SubtitleCue] = []
        for cue in cues {
            let text = cleanText(cue.text)
            guard !text.isEmpty else { continue }
            cleanedCues.append(SubtitleCue(start: cue.start, duration: cue.duration, text: text))
        }

        // Ordenar por start
        cleanedCues.sort { $0.start < $1.start }

        guard !cleanedCues.isEmpty else { return [] }

        var segments: [TranscriptionSegment] = []
        for i in 0..<cleanedCues.count {
            let cur = cleanedCues[i]
            var endTime = cur.start + cur.duration
            if i + 1 < cleanedCues.count {
                let next = cleanedCues[i + 1]
                if next.start > cur.start {
                    endTime = min(endTime, next.start)
                }
            }
            endTime = max(cur.start + 0.05, endTime)

            let segment = TranscriptionSegment(
                id: UUID(),
                startTime: cur.start,
                endTime: endTime,
                text: cur.text,
                speaker: nil,
                isFavorite: false,
                isDeleted: false,
                originalText: nil,
                editHistory: [],
                words: nil,
                translations: nil
            )
            segments.append(segment)
        }

        return segments
    }

    /// Parsea el formato JSON3 de YouTube (`events[].tStartMs`, `dDurationMs`, `segs[].utf8`).
    public static func cues(fromJSON3 data: Data) -> [SubtitleCue] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let events = json["events"] as? [[String: Any]] else {
            return []
        }

        var cues: [SubtitleCue] = []
        for event in events {
            guard let segs = event["segs"] as? [[String: Any]], !segs.isEmpty else {
                continue
            }
            let rawText = segs.compactMap { $0["utf8"] as? String }.joined()
            let cleaned = cleanText(rawText)
            guard !cleaned.isEmpty else { continue }

            let startMs = event["tStartMs"] as? Int ?? (event["tStartMs"] as? Double).map(Int.init) ?? 0
            let durationMs = event["dDurationMs"] as? Int ?? (event["dDurationMs"] as? Double).map(Int.init) ?? 0

            let start = Double(startMs) / 1000.0
            let duration = Double(durationMs) / 1000.0

            cues.append(SubtitleCue(start: start, duration: duration, text: cleaned))
        }

        return cues
    }
}
