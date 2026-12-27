import AppKit
import CoreText

/// The document as an A4 PDF: dark text on white, as many pages as it needs, with its title and number on each.
struct PDFExportGenerator: ExportGenerator {
    private static let page = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
    private static let text = page.insetBy(dx: 64, dy: 68)
    /// A heading does not stay alone at the end of a page.
    private static let keepWithNext = NSAttributedString.Key("keepWithNext")

    func generate(from document: ExportDocument) throws -> Data {
        guard !document.isEmpty || !document.summary.isEmpty else { throw ExportError.noContent }
        let body = attributedBody(of: document)
        if document.isRightToLeft { Self.readFromRight(body) }
        let framesetter = CTFramesetterCreateWithAttributedString(body)
        let pages = Self.pages(of: body, framesetter: framesetter)

        let data = NSMutableData()
        var box = Self.page
        let info = [kCGPDFContextTitle: document.title, kCGPDFContextCreator: "Transcriptor X"] as CFDictionary
        guard !pages.isEmpty, let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, info) else { throw ExportError.pdfRenderingFailed }
        for (index, range) in pages.enumerated() {
            context.beginPDFPage(nil)
            CTFrameDraw(CTFramesetterCreateFrame(framesetter, range, CGPath(rect: Self.text, transform: nil), nil), context)
            if index > 0 { Self.draw(document.title, y: Self.page.maxY - 40, in: context) }
            Self.draw("\(index + 1) / \(pages.count)", y: 34, in: context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    // MARK: - Pages

    private static func pages(of body: NSAttributedString, framesetter: CTFramesetter) -> [CFRange] {
        var pages: [CFRange] = []
        var start = 0
        while start < body.length {
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: start, length: 0), CGPath(rect: text, transform: nil), nil)
            var end = start + CTFrameGetVisibleStringRange(frame).length
            guard end > start else { break }
            if end < body.length {
                let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
                for line in lines.reversed() {
                    let first = CTLineGetStringRange(line).location
                    guard first > start, body.attribute(keepWithNext, at: first, effectiveRange: nil) != nil else { break }
                    end = first
                }
            }
            pages.append(CFRange(location: start, length: end - start))
            start = end
        }
        return pages
    }

    /// One centred line, cut with «…» when it does not fit.
    private static func draw(_ string: String, y: CGFloat, in context: CGContext) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes(.systemFont(ofSize: 9), gray: 0.45)))
        let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes(.systemFont(ofSize: 9), gray: 0.45)))
        let shown = CTLineCreateTruncatedLine(line, text.width, .end, dots) ?? line
        context.textPosition = CGPoint(x: page.midX - CTLineGetTypographicBounds(shown, nil, nil, nil) / 2, y: y)
        CTLineDraw(shown, context)
    }

    // MARK: - Text

    private static func attributes(
        _ font: NSFont, gray: CGFloat = 0.1, color: CGColor? = nil, after: CGFloat = 0, before: CGFloat = 0, indent: CGFloat = 0
    ) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = after
        style.paragraphSpacingBefore = before
        style.lineHeightMultiple = 1.2
        style.headIndent = indent
        style.tabStops = indent > 0 ? [NSTextTab(textAlignment: .left, location: indent)] : []
        return [.font: font, .paragraphStyle: style,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color ?? CGColor(gray: gray, alpha: 1)]
    }

    /// Each line starts on the right, and so does the column of the times.
    private static func readFromRight(_ body: NSMutableAttributedString) {
        body.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: body.length)) { value, range, _ in
            guard let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
            style.baseWritingDirection = .rightToLeft
            style.alignment = .right
            body.addAttribute(.paragraphStyle, value: style, range: range)
        }
    }

    private func attributedBody(of document: ExportDocument) -> NSMutableAttributedString {
        let body = NSMutableAttributedString()
        func add(_ string: String, _ attributes: [NSAttributedString.Key: Any]) {
            body.append(NSAttributedString(string: string, attributes: attributes))
        }
        add(document.title + "\n", Self.attributes(.systemFont(ofSize: 20, weight: .bold), after: 6))
        add(document.details.joined(separator: "  ·  ") + "\n", Self.attributes(.systemFont(ofSize: 9.5), gray: 0.4, after: 18))

        addSummary(document.summary, add)

        guard !document.segments.isEmpty else {
            for paragraph in document.paragraphs { add(paragraph + "\n", Self.attributes(.systemFont(ofSize: 11), after: 9)) }
            return body
        }

        let font = NSFont.systemFont(ofSize: 11)
        let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)
        let widest = document.segments.last?.formattedStartTime ?? ""
        let indent = ceil((widest as NSString).size(withAttributes: [.font: timeFont]).width) + 14
        let time = Self.attributes(timeFont, gray: 0.45, after: 5, indent: indent)
        let text = Self.attributes(font, after: 5, indent: indent)
        var speaker: Int?
        for segment in document.segments {
            if document.hasSpeakers, segment.speaker != speaker {
                speaker = segment.speaker
                var label = Self.attributes(.systemFont(ofSize: 11, weight: .semibold), color: Self.color(of: speaker ?? 0), after: 3, before: 10)
                label[Self.keepWithNext] = true
                add(document.speakerLabel(speaker ?? 0) + "\n", label)
            }
            add(segment.formattedStartTime + "\t", time)
            // A line break inside a segment stays in its column.
            add(segment.text.replacingOccurrences(of: "\n", with: "\u{2028}") + "\n", text)
        }
        return body
    }

    private func addSummary(_ summary: SummaryOutline, _ add: (String, [NSAttributedString.Key: Any]) -> Void) {
        guard !summary.isEmpty else { return }
        func heading(_ text: String, size: CGFloat, before: CGFloat) {
            var attributes = Self.attributes(.systemFont(ofSize: size, weight: .semibold), after: 6, before: before)
            attributes[Self.keepWithNext] = true
            add(text + "\n", attributes)
        }
        for line in summary.lines {
            switch line.kind {
            case .title: heading(line.text, size: 15, before: 16)
            case .heading: heading(line.text, size: 12, before: 10)
            case .item(let level):
                let item = Self.attributes(.systemFont(ofSize: 11), after: 4, indent: CGFloat(level + 1) * 14)
                add(String(repeating: "\t", count: level) + "•\t", item)
                if let person = line.person { add(person + ": ", item.merging([.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]) { $1 }) }
                add(line.text, item)
                if let time = line.time { add("  " + time, Self.attributes(.monospacedDigitSystemFont(ofSize: 9, weight: .regular), gray: 0.45, after: 4, indent: CGFloat(level + 1) * 14)) }
                add("\n", item)
            case .text: add(line.text + "\n", Self.attributes(.systemFont(ofSize: 11), after: 6))
            }
        }
        heading(SummaryOutline.transcript, size: 15, before: 24)
    }

    /// The six colours of the speakers, dark enough to read them on paper.
    private static func color(of speaker: Int) -> CGColor {
        let colors: [(CGFloat, CGFloat, CGFloat)] = [
            (0.00, 0.35, 0.65), (0.66, 0.30, 0.00), (0.08, 0.42, 0.20), (0.45, 0.18, 0.62), (0.70, 0.08, 0.28), (0.05, 0.42, 0.45),
        ]
        let (red, green, blue) = colors[speaker % colors.count]
        return CGColor(red: red, green: green, blue: blue, alpha: 1)
    }
}
