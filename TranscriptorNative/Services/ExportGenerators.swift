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
        guard !document.isEmpty else { throw ExportError.noContent }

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

        if document.segments.isEmpty {
            // Plain text mode
            html += """
                        <div class="plain-text">
                            \(formatPlainTextAsHTML(document.plainText))
                        </div>
            """
        } else if document.hasSpeakers {
            // Speaker-grouped mode
            html += buildSpeakerHTML(from: document)
        } else {
            // Segment table mode (no speakers)
            html += buildSegmentTableHTML(from: document)
        }

        html += """
                </main>

                <footer class="doc-footer">
                    <p>\(TXL.t("export.footer", "Exportado desde Transcriptor X"))</p>
                </footer>
            </div>
        </body>
        </html>
        """

        return html
    }

    // MARK: - CSS

    private var cssStyles: String {
        """
        * { margin: 0; padding: 0; box-sizing: border-box; }

        body {
            font-family: -apple-system, BlinkMacSystemFont, 'SF Pro Text', 'Helvetica Neue', sans-serif;
            background: #0a0a0f;
            color: #e8e8ec;
            line-height: 1.7;
            -webkit-font-smoothing: antialiased;
        }

        .container {
            max-width: 860px;
            margin: 0 auto;
            padding: 48px 32px;
        }

        .doc-header {
            margin-bottom: 40px;
            padding-bottom: 24px;
            border-bottom: 1px solid rgba(255,255,255,0.08);
        }

        .doc-header h1 {
            font-size: 28px;
            font-weight: 700;
            color: #ffffff;
            margin-bottom: 12px;
            letter-spacing: -0.02em;
        }

        .meta {
            display: flex;
            flex-wrap: wrap;
            gap: 16px;
        }

        .meta-item {
            font-size: 13px;
            color: #8e8e93;
            background: rgba(255,255,255,0.04);
            padding: 4px 12px;
            border-radius: 20px;
        }

        .content {
            margin-bottom: 48px;
        }

        .plain-text {
            font-size: 15px;
            line-height: 1.8;
            color: #d1d1d6;
            white-space: pre-wrap;
        }

        .plain-text p {
            margin-bottom: 16px;
        }

        /* Segment Table */
        .segment-table {
            width: 100%;
            border-collapse: collapse;
        }

        .segment-table th {
            text-align: start;
            font-size: 11px;
            font-weight: 600;
            text-transform: uppercase;
            letter-spacing: 0.05em;
            color: #636366;
            padding: 8px 12px;
            border-bottom: 1px solid rgba(255,255,255,0.08);
        }

        .segment-table td {
            padding: 10px 12px;
            font-size: 14px;
            vertical-align: top;
            border-bottom: 1px solid rgba(255,255,255,0.03);
        }

        .segment-table tr:hover {
            background: rgba(255,255,255,0.02);
        }

        .time-cell {
            color: #8e8e93;
            font-family: 'SF Mono', 'Menlo', monospace;
            font-size: 12px;
            white-space: nowrap;
        }

        .text-cell {
            color: #e8e8ec;
        }

        /* Speaker blocks */
        .speaker-block {
            margin-bottom: 24px;
        }

        .speaker-label {
            display: inline-block;
            font-size: 12px;
            font-weight: 700;
            text-transform: uppercase;
            letter-spacing: 0.05em;
            padding: 3px 10px;
            border-radius: 6px;
            margin-bottom: 8px;
        }

        .speaker-segment {
            padding-block: 6px;
            padding-inline-start: 16px;
            border-inline-start: 2px solid rgba(255,255,255,0.06);
            margin-bottom: 4px;
        }

        .speaker-segment .timestamp {
            font-family: 'SF Mono', 'Menlo', monospace;
            font-size: 11px;
            color: #636366;
            margin-inline-end: 8px;
        }

        .speaker-segment .text {
            font-size: 14px;
            color: #d1d1d6;
        }

        /* Speaker colors */
        .speaker-0 { color: #5AC8FA; background: rgba(90,200,250,0.12); }
        .speaker-1 { color: #FF9F0A; background: rgba(255,159,10,0.12); }
        .speaker-2 { color: #30D158; background: rgba(48,209,88,0.12); }
        .speaker-3 { color: #BF5AF2; background: rgba(191,90,242,0.12); }
        .speaker-4 { color: #FF375F; background: rgba(255,55,95,0.12); }
        .speaker-5 { color: #64D2FF; background: rgba(100,210,255,0.12); }
        .speaker-border-0 { border-inline-start-color: #5AC8FA; }
        .speaker-border-1 { border-inline-start-color: #FF9F0A; }
        .speaker-border-2 { border-inline-start-color: #30D158; }
        .speaker-border-3 { border-inline-start-color: #BF5AF2; }
        .speaker-border-4 { border-inline-start-color: #FF375F; }
        .speaker-border-5 { border-inline-start-color: #64D2FF; }

        .doc-footer {
            text-align: center;
            padding-top: 24px;
            border-top: 1px solid rgba(255,255,255,0.06);
            font-size: 12px;
            color: #48484a;
        }

        @media print {
            body { background: white; color: #1c1c1e; }
            .doc-header { border-bottom-color: #e5e5ea; }
            .doc-header h1 { color: #1c1c1e; }
            .meta-item { background: #f2f2f7; color: #3a3a3c; }
            .segment-table td { border-bottom-color: #e5e5ea; }
            .segment-table th { border-bottom-color: #c7c7cc; color: #3a3a3c; }
            .text-cell, .plain-text, .speaker-segment .text { color: #1c1c1e; }
            .time-cell { color: #636366; }
            .doc-footer { border-top-color: #e5e5ea; color: #aeaeb2; }
            .segment-table tr:hover { background: transparent; }
        }
        """
    }

    // MARK: - Content Builders

    private func buildSegmentTableHTML(from document: ExportDocument) -> String {
        var html = """
                    <table class="segment-table">
                        <thead>
                            <tr>
                                <th>\(TXL.t("export.column.time", "Tiempo"))</th>
                                <th>\(TXL.t("export.column.text", "Texto"))</th>
                            </tr>
                        </thead>
                        <tbody>
        """

        for segment in document.segments {
            html += """
                            <tr>
                                <td class="time-cell">\(segment.formattedStartTime)</td>
                                <td class="text-cell">\(escapeHTML(segment.text))</td>
                            </tr>
            """
        }

        html += """
                        </tbody>
                    </table>
        """
        return html
    }

    private func buildSpeakerHTML(from document: ExportDocument) -> String {
        var html = ""
        var currentSpeaker: Int? = nil

        for segment in document.segments {
            if segment.speaker != currentSpeaker {
                // Close previous block
                if currentSpeaker != nil {
                    html += "            </div>\n"
                }
                currentSpeaker = segment.speaker
                let speakerIndex = currentSpeaker ?? 0
                let colorClass = "speaker-\(speakerIndex % 6)"
                let borderClass = "speaker-border-\(speakerIndex % 6)"

                html += """
                        <div class="speaker-block">
                            <span class="speaker-label \(colorClass)">\(document.speakerLabel(speakerIndex))</span>
                """
                _ = borderClass // used below per segment
            }

            let borderClass = "speaker-border-\((segment.speaker ?? 0) % 6)"
            html += """
                            <div class="speaker-segment \(borderClass)">
                                <span class="timestamp">\(segment.formattedStartTime)</span>
                                <span class="text">\(escapeHTML(segment.text))</span>
                            </div>
            """
        }

        // Close last block
        if currentSpeaker != nil {
            html += "            </div>\n"
        }

        return html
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
        guard !document.isEmpty else { throw ExportError.noContent }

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
            <w:style w:type="paragraph" w:styleId="Title">
                <w:name w:val="Title"/>
                <w:pPr><w:spacing w:after="240"/></w:pPr>
                <w:rPr>
                    <w:b/><w:sz w:val="52"/><w:szCs w:val="52"/>
                    <w:color w:val="1C1C1E"/>
                </w:rPr>
            </w:style>
            <w:style w:type="paragraph" w:styleId="Metadata">
                <w:name w:val="Metadata"/>
                <w:pPr><w:spacing w:after="60"/></w:pPr>
                <w:rPr>
                    <w:sz w:val="20"/><w:szCs w:val="20"/>
                    <w:color w:val="8E8E93"/>
                </w:rPr>
            </w:style>
            <w:style w:type="paragraph" w:styleId="SpeakerLabel">
                <w:name w:val="Speaker Label"/>
                <w:pPr><w:spacing w:before="240" w:after="80"/></w:pPr>
                <w:rPr>
                    <w:b/><w:sz w:val="22"/><w:szCs w:val="22"/>
                    <w:color w:val="5AC8FA"/>
                </w:rPr>
            </w:style>
            <w:style w:type="paragraph" w:styleId="Timestamp">
                <w:name w:val="Timestamp"/>
                <w:pPr><w:spacing w:after="40"/></w:pPr>
                <w:rPr>
                    <w:sz w:val="18"/><w:szCs w:val="18"/>
                    <w:color w:val="636366"/>
                    <w:rFonts w:ascii="Menlo" w:hAnsi="Menlo"/>
                </w:rPr>
            </w:style>
            <w:style w:type="paragraph" w:styleId="BodyText">
                <w:name w:val="Body Text"/>
                <w:pPr><w:spacing w:after="120"/></w:pPr>
                <w:rPr>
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
                    body += paragraph(text: document.speakerLabel(currentSpeaker ?? 0), style: "SpeakerLabel", direction: direction)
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
    private func paragraph(text: String, style: String, direction: String) -> String {
        """
        <w:p>
            <w:pPr><w:pStyle w:val="\(style)"/>\(direction)</w:pPr>
            <w:r>\(direction.isEmpty ? "" : "<w:rPr><w:rtl/></w:rPr>")<w:t xml:space="preserve">\(text)</w:t></w:r>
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
