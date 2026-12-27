import Foundation

// MARK: - Export Generator Protocol

protocol ExportGenerator {
    func generate(from document: ExportDocument) throws -> Data
}

// MARK: - Export Errors

enum ExportError: LocalizedError {
    case noContent
    case noSegments
    case pdfRenderingFailed
    case docxPackagingFailed

    var errorDescription: String? {
        switch self {
        case .noContent: return TXL.t("export.error.empty", "No hay contenido para exportar")
        case .noSegments: return TXL.t("export.error.noSegments", "Este documento no tiene segmentos con tiempo")
        case .pdfRenderingFailed: return TXL.t("export.error.pdf", "No se pudo crear el PDF")
        case .docxPackagingFailed: return TXL.t("export.error.docx", "No se pudo crear el documento de Word")
        }
    }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// MARK: - CSV Generator
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

struct CSVExportGenerator: ExportGenerator {
    /// When false, outputs only Text+Favorite columns (simple mode).
    var includeTimestamps: Bool = true

    func generate(from document: ExportDocument) throws -> Data {
        guard !document.isEmpty else { throw ExportError.noContent }

        var csv = "\u{FEFF}" // UTF-8 BOM for Excel/Windows compatibility
        let textColumn = TXL.t("export.column.text", "Texto")
        let favoriteColumn = TXL.t("segment.favorite", "Favorito")
        let yes = TXL.t("common.yes", "Sí")

        if document.segments.isEmpty {
            // Plain text fallback: single column
            csv += textColumn + "\r\n"
            csv += csvEscape(document.plainText) + "\r\n"
        } else if !includeTimestamps {
            // Simple mode: Text + Favorite only
            csv += textColumn + "," + favoriteColumn + "\r\n"
            for segment in document.segments {
                var fields: [String] = []
                fields.append(csvEscape(segment.text))
                fields.append(segment.isFavorite ? yes : "")
                csv += fields.joined(separator: ",") + "\r\n"
            }
        } else {
            // Structured mode: full timestamp + speaker + favorite columns
            var headers = [TXL.t("times.start", "Inicio"), TXL.t("times.end", "Fin"), TXL.t("details.duration", "Duración")]
            if document.hasSpeakers { headers.append(TXL.t("segment.speaker", "Hablante")) }
            headers += [textColumn, favoriteColumn]

            csv += headers.joined(separator: ",") + "\r\n"

            // Rows
            for segment in document.segments {
                var fields: [String] = []
                fields.append(csvEscape(segment.formattedStartTime))
                fields.append(csvEscape(segment.formattedEndTime))
                fields.append(csvEscape(segment.formattedDuration))
                if document.hasSpeakers {
                    let speaker = segment.speaker.map { document.speakerLabel($0) } ?? ""
                    fields.append(csvEscape(speaker))
                }
                fields.append(csvEscape(segment.text))
                fields.append(segment.isFavorite ? yes : "")
                csv += fields.joined(separator: ",") + "\r\n"
            }
        }

        guard let data = csv.data(using: .utf8) else { throw ExportError.noContent }
        return data
    }

    /// RFC 4180 compliant CSV field escaping
    private func csvEscape(_ field: String) -> String {
        let needsQuoting = field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r")
        if needsQuoting {
            let escaped = field.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        return field
    }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// MARK: - HTML Generator
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

struct HTMLExportGenerator: ExportGenerator {
    func generate(from document: ExportDocument) throws -> Data {
        guard !document.isEmpty || !document.summary.isEmpty else { throw ExportError.noContent }

        let html = buildHTML(from: document)
        guard let data = html.data(using: .utf8) else { throw ExportError.noContent }
        return data
    }

    func buildHTML(from document: ExportDocument) -> String {
        var html = """
        <!DOCTYPE html>
        <html lang="\(document.language)" dir="\(document.isRightToLeft ? "rtl" : "ltr")">
        <head>
            <meta charset="UTF-8">
            <meta name="viewport" content="width=device-width, initial-scale=1.0">
            <title>\(escapeHTML(document.title))</title>
            <style>
                \(cssStyles)
            </style>
        </head>
        <body>
            <div class="container">
                <header class="doc-header">
                    <h1>\(escapeHTML(document.title))</h1>
                    <div class="meta">
                        \(document.details.map { "<span class=\"meta-item\">\(escapeHTML($0))</span>" }.joined(separator: "\n                        "))
                    </div>
                </header>

                <main class="content">
        """

        html += summaryHTML(document.summary)

        if document.segments.isEmpty {
            // Plain text mode
            html += """
                        <div class="plain-text">
                            \(formatPlainTextAsHTML(document.plainText))
                        </div>
            """
        } else {
            html += linesHTML(from: document)
        }

        html += """
                </main>
            </div>
        </body>
        </html>
        """

        return html
    }

    // MARK: - CSS

    private var cssStyles: String {
        """
        :root {
            color-scheme: light dark;
            --paper: #ffffff; --ink: #1a1a1a; --quiet: #565656; --line: #e2e2e2;
            --s0: #1f62c4; --s1: #16754e; --s2: #b02a72; --s3: #0e7287; --s4: #6a4fc0; --s5: #656c10;
        }
        @media (prefers-color-scheme: dark) {
            :root {
                --paper: #1a1a1a; --ink: #ececec; --quiet: #ababab; --line: #2e2e2e;
                --s0: #6ba6ff; --s1: #5ccfa0; --s2: #f58bc0; --s3: #4fc3d9; --s4: #b9a7f5; --s5: #c3cc62;
            }
        }
        * { margin: 0; padding: 0; box-sizing: border-box; }
        body {
            font: 16px/1.6 -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif;
            background: var(--paper);
            color: var(--ink);
        }
        .container { max-width: 72ch; margin: 0 auto; padding: 64px 24px; }
        h1 { font-size: 28px; line-height: 1.2; font-weight: 650; margin-bottom: 8px; text-wrap: balance; }
        h2 { font-size: 20px; line-height: 1.25; font-weight: 600; margin: 48px 0 16px; }
        h3 { font-size: 16px; line-height: 1.25; font-weight: 600; margin: 24px 0 8px; }
        .meta { display: flex; flex-wrap: wrap; gap: 4px 16px; font-size: 14px; color: var(--quiet); }
        .content { margin-top: 48px; }
        p + p { margin-top: 16px; }
        ul { padding-inline-start: 24px; }
        li { margin-bottom: 4px; }
        time { color: var(--quiet); font-size: 14px; font-variant-numeric: tabular-nums; }
        .line { display: grid; grid-template-columns: 64px 1fr; gap: 8px; margin-bottom: 8px; }
        .line time { line-height: 24px; }
        .speaker { font-weight: 600; margin: 32px 0 8px; }
        .speaker-0 { color: var(--s0); } .speaker-1 { color: var(--s1); } .speaker-2 { color: var(--s2); }
        .speaker-3 { color: var(--s3); } .speaker-4 { color: var(--s4); } .speaker-5 { color: var(--s5); }
        @media print { .container { padding: 0; } }
        """
    }

    // MARK: - Content Builders

    private func linesHTML(from document: ExportDocument) -> String {
        var html = ""
        var speaker: Int?
        for segment in document.segments {
            if document.hasSpeakers, segment.speaker != speaker, let new = segment.speaker {
                html += "<p class=\"speaker speaker-\(new % 6)\">\(escapeHTML(document.speakerLabel(new)))</p>\n"
                speaker = new
            }
            html += "<div class=\"line\"><time>\(segment.formattedStartTime)</time><span>\(escapeHTML(segment.text))</span></div>\n"
        }
        return html
    }

    private func summaryHTML(_ summary: SummaryOutline) -> String {
        guard !summary.isEmpty else { return "" }
        var html = "", level: Int?
        for line in summary.lines {
            var next: Int?
            if case .item(let own) = line.kind { next = own }
            for _ in (next ?? -1)..<max(level ?? -1, next ?? -1) { html += "</ul>\n" }
            for _ in (level ?? -1)..<max(next ?? -1, level ?? -1) { html += "<ul>\n" }
            level = next
            let text = (line.person.map { "<strong>\(escapeHTML($0)):</strong> " } ?? "") + escapeHTML(line.text)
            switch line.kind {
            case .title: html += "<h2>\(text)</h2>\n"
            case .heading: html += "<h3>\(text)</h3>\n"
            case .item: html += "<li>\(text)\(line.time.map { " <time>\($0)</time>" } ?? "")</li>\n"
            case .text: html += "<p>\(text)</p>\n"
            }
        }
        for _ in 0..<((level ?? -1) + 1) { html += "</ul>\n" }
        return html + "<h2>\(escapeHTML(SummaryOutline.transcript))</h2>\n"
    }

    // MARK: - Utilities

    private func escapeHTML(_ string: String) -> String {
        string
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func formatPlainTextAsHTML(_ text: String) -> String {
        let paragraphs = text.components(separatedBy: "\n\n")
        return paragraphs.map { "<p>\(escapeHTML($0))</p>" }.joined(separator: "\n")
    }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// MARK: - DOCX Generator
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

struct DOCXExportGenerator {
    func generate(from document: ExportDocument) async throws -> Data {
        guard !document.isEmpty || !document.summary.isEmpty else { throw ExportError.noContent }

        // Create temporary directory for DOCX structure
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("docx_\(UUID().uuidString)")

        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            // Create directory structure
            let relsDir = tempDir.appendingPathComponent("_rels")
            let wordDir = tempDir.appendingPathComponent("word")
            let wordRelsDir = wordDir.appendingPathComponent("_rels")
            try FileManager.default.createDirectory(at: relsDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: wordRelsDir, withIntermediateDirectories: true)

            // 1. [Content_Types].xml
            try contentTypesXML().write(
                to: tempDir.appendingPathComponent("[Content_Types].xml"),
                atomically: true, encoding: .utf8
            )

            // 2. _rels/.rels
            try relsXML().write(
                to: relsDir.appendingPathComponent(".rels"),
                atomically: true, encoding: .utf8
            )

            // 3. word/_rels/document.xml.rels
            try wordRelsXML().write(
                to: wordRelsDir.appendingPathComponent("document.xml.rels"),
                atomically: true, encoding: .utf8
            )

            // 4. word/styles.xml
            try stylesXML().write(
                to: wordDir.appendingPathComponent("styles.xml"),
                atomically: true, encoding: .utf8
            )

            // 5. word/document.xml
            try documentXML(from: document).write(
                to: wordDir.appendingPathComponent("document.xml"),
                atomically: true, encoding: .utf8
            )

            // Create ZIP
            let zipURL = tempDir.appendingPathComponent("export.docx")
            let zip = try await ProcessRunner.run(
                URL(fileURLWithPath: "/usr/bin/zip"), ["-r", "-q", zipURL.path, "[Content_Types].xml", "_rels", "word"], in: tempDir)
            guard zip.status == 0 else { throw ExportError.docxPackagingFailed }

            return try Data(contentsOf: zipURL)
        } catch let error as ExportError {
            throw error
        } catch {
            throw ExportError.docxPackagingFailed
        }
    }

    // MARK: - XML Parts

    private func contentTypesXML() -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
            <Default Extension="xml" ContentType="application/xml"/>
            <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
            <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
        </Types>
        """
    }

    private func relsXML() -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
            <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
        </Relationships>
        """
    }

    private func wordRelsXML() -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
            <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
        </Relationships>
        """
    }

    private func stylesXML() -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
            <w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/></w:rPr></w:rPrDefault></w:docDefaults>
            <w:style w:type="paragraph" w:styleId="Title">
                <w:name w:val="Title"/>
                <w:pPr><w:spacing w:after="240"/></w:pPr>
                <w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/>
                    <w:b/><w:sz w:val="52"/><w:szCs w:val="52"/>
                    <w:color w:val="1C1C1E"/>
                </w:rPr>
            </w:style>
            <w:style w:type="paragraph" w:styleId="Metadata">
                <w:name w:val="Metadata"/>
                <w:pPr><w:spacing w:after="60"/></w:pPr>
                <w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/>
                    <w:sz w:val="20"/><w:szCs w:val="20"/>
                    <w:color w:val="565656"/>
                </w:rPr>
            </w:style>
            <w:style w:type="paragraph" w:styleId="Heading1">
                <w:name w:val="heading 1"/>
                <w:pPr><w:keepNext/><w:spacing w:before="480" w:after="160"/><w:outlineLvl w:val="0"/></w:pPr>
                <w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/><w:b/><w:sz w:val="34"/><w:szCs w:val="34"/><w:color w:val="1C1C1E"/></w:rPr>
            </w:style>
            <w:style w:type="paragraph" w:styleId="Heading2">
                <w:name w:val="heading 2"/>
                <w:pPr><w:keepNext/><w:spacing w:before="240" w:after="80"/><w:outlineLvl w:val="1"/></w:pPr>
                <w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/><w:b/><w:sz w:val="26"/><w:szCs w:val="26"/><w:color w:val="1C1C1E"/></w:rPr>
            </w:style>
            <w:style w:type="paragraph" w:styleId="SpeakerLabel">
                <w:name w:val="Speaker Label"/>
                <w:pPr><w:spacing w:before="240" w:after="80"/></w:pPr>
                <w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/>
                    <w:b/><w:sz w:val="22"/><w:szCs w:val="22"/>
                    <w:color w:val="1F62C4"/>
                </w:rPr>
            </w:style>
            <w:style w:type="paragraph" w:styleId="Timestamp">
                <w:name w:val="Timestamp"/>
                <w:pPr><w:spacing w:after="40"/></w:pPr>
                <w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/>
                    <w:sz w:val="18"/><w:szCs w:val="18"/>
                    <w:color w:val="636366"/>
                    <w:rFonts w:ascii="Menlo" w:hAnsi="Menlo"/>
                </w:rPr>
            </w:style>
            <w:style w:type="paragraph" w:styleId="BodyText">
                <w:name w:val="Body Text"/>
                <w:pPr><w:spacing w:after="120"/></w:pPr>
                <w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/>
                    <w:sz w:val="24"/><w:szCs w:val="24"/>
                    <w:color w:val="1C1C1E"/>
                </w:rPr>
            </w:style>
        </w:styles>
        """
    }

    private func documentXML(from document: ExportDocument) -> String {
        var body = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
            <w:body>
        """

        let direction = document.isRightToLeft ? "<w:bidi/>" : ""

        // Title
        body += paragraph(text: escapeXML(document.title), style: "Title", direction: direction)

        // Metadata
        body += paragraph(text: escapeXML(document.details.joined(separator: " · ")), style: "Metadata", direction: direction)

        // Separator (empty paragraph)
        body += "<w:p><w:pPr><w:pBdr><w:bottom w:val=\"single\" w:sz=\"4\" w:space=\"1\" w:color=\"E5E5EA\"/></w:pBdr></w:pPr></w:p>"

        if !document.summary.isEmpty {
            for line in document.summary.lines {
                switch line.kind {
                case .title: body += paragraph(text: escapeXML(line.text), style: "Heading1", direction: direction)
                case .heading: body += paragraph(text: escapeXML(line.text), style: "Heading2", direction: direction)
                case .item(let level):
                    body += paragraph(text: "•\u{2002}" + escapeXML(line.sentence), style: "BodyText", direction: direction + "<w:ind w:left=\"\(360 * (level + 1))\" w:hanging=\"240\"/>",
                                      isRightToLeft: !direction.isEmpty)
                case .text: body += paragraph(text: escapeXML(line.text), style: "BodyText", direction: direction)
                }
            }
            body += paragraph(text: escapeXML(SummaryOutline.transcript), style: "Heading1", direction: direction)
        }

        if document.segments.isEmpty {
            // Plain text
            let paragraphs = document.plainText.components(separatedBy: "\n\n")
            for para in paragraphs {
                let trimmed = para.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    body += paragraph(text: escapeXML(trimmed), style: "BodyText", direction: direction)
                }
            }
        } else if document.hasSpeakers {
            // Speaker-grouped
            var currentSpeaker: Int? = nil
            for segment in document.segments {
                if segment.speaker != currentSpeaker {
                    currentSpeaker = segment.speaker
                    body += paragraph(text: escapeXML(document.speakerLabel(currentSpeaker ?? 0)), style: "SpeakerLabel", direction: direction)
                }
                // Timestamp + text in a single paragraph with mixed runs
                body += timestampTextParagraph(
                    timestamp: segment.formattedStartTime,
                    text: escapeXML(segment.text),
                    direction: direction
                )
            }
        } else {
            // Segments without speakers
            for segment in document.segments {
                body += timestampTextParagraph(
                    timestamp: segment.formattedStartTime,
                    text: escapeXML(segment.text),
                    direction: direction
                )
            }
        }

        body += """
            </w:body>
        </w:document>
        """
        return body
    }

    // MARK: - XML Helpers

    /// `direction` is `<w:bidi/>` in a text that is read from right to left, and nothing in the others.
    private func paragraph(text: String, style: String, direction: String, isRightToLeft: Bool? = nil) -> String {
        """
        <w:p>
            <w:pPr><w:pStyle w:val="\(style)"/>\(direction)</w:pPr>
            <w:r>\(isRightToLeft ?? !direction.isEmpty ? "<w:rPr><w:rtl/></w:rPr>" : "")<w:t xml:space="preserve">\(text)</w:t></w:r>
        </w:p>
        """
    }

    private func timestampTextParagraph(timestamp: String, text: String, direction: String) -> String {
        """
        <w:p>
            <w:pPr><w:pStyle w:val="BodyText"/>\(direction)</w:pPr>
            <w:r>
                <w:rPr>
                    <w:sz w:val="18"/><w:szCs w:val="18"/>
                    <w:color w:val="636366"/>
                    <w:rFonts w:ascii="Menlo" w:hAnsi="Menlo"/>
                </w:rPr>
                <w:t xml:space="preserve">[\(timestamp)] </w:t>
            </w:r>
            <w:r>\(direction.isEmpty ? "" : "<w:rPr><w:rtl/></w:rPr>")<w:t xml:space="preserve">\(text)</w:t></w:r>
        </w:p>
        """
    }

    private func escapeXML(_ string: String) -> String {
        string
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// MARK: - JSON Generator
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

struct JSONExportGenerator: ExportGenerator {
    func generate(from document: ExportDocument) throws -> Data {
        guard !document.isEmpty else { throw ExportError.noContent }

        struct JSONSegment: Codable {
            let start: Double
            let end: Double
            let text: String
            let speaker: Int?
            let favorite: Bool
        }
        struct JSONPayload: Codable {
            let title: String
            let createdAt: Date
            let duration: Double
            let language: String
            let model: String?
            let plainText: String
            let segments: [JSONSegment]
        }

        let payload = JSONPayload(
            title: document.title,
            createdAt: document.createdAt,
            duration: document.duration,
            language: document.language,
            model: document.modelId,
            plainText: document.plainText,
            segments: document.segments.map {
                JSONSegment(start: $0.startTime, end: $0.endTime, text: $0.text,
                            speaker: $0.speaker, favorite: $0.isFavorite)
            }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(payload)
    }
}

// MARK: - Avid CMX3600

/// CMX3600 EDL for video post-production (Avid/Premiere/Resolve).
struct AvidExportGenerator: ExportGenerator {
    var fps: Int = 25

    func generate(from document: ExportDocument) throws -> Data {
        guard !document.isEmpty, !document.segments.isEmpty else { throw ExportError.noSegments }

        func tc(_ t: TimeInterval) -> String {
            let clamped = max(0, t)
            let frames = Int((clamped.truncatingRemainder(dividingBy: 1)) * Double(fps))
            let total = Int(clamped)
            return String(format: "%02d:%02d:%02d:%02d",
                          total / 3600, (total % 3600) / 60, total % 60, frames)
        }

        var lines: [String] = []
        for (i, seg) in document.segments.enumerated() {
            lines.append(String(
                format: "%03d  AX       V     C        %@ %@ %@ %@",
                i + 1, tc(seg.startTime), tc(seg.endTime),
                tc(seg.startTime), tc(seg.endTime)))
            lines.append("* FROM CLIP NAME: \(document.title)")
        }
        return Data(lines.joined(separator: "\n").appending("\n").utf8)
    }
}
