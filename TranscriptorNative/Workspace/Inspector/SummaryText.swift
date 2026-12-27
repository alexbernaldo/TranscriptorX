import SwiftUI

/// The summary as the AI writes it, with its headings, lists and bold text instead of their marks.
struct SummaryText: View {
    let markdown: String

    struct Line: Equatable {
        enum Kind: Equatable { case heading, item(level: Int), text }
        let kind: Kind
        let text: AttributedString
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s4) {
            ForEach(Array(Self.lines(of: markdown).enumerated()), id: \.offset) { index, line in
                switch line.kind {
                case .heading:
                    text(line).fontWeight(.semibold).padding(.top, index == 0 ? 0 : TX.Space.s8).accessibilityAddTraits(.isHeader)
                case .item(let level):
                    HStack(alignment: .firstTextBaseline, spacing: TX.Space.s8) {
                        Text(verbatim: "•").foregroundStyle(TX.Colors.textSecondary).accessibilityHidden(true)
                        text(line)
                    }
                    .padding(.leading, CGFloat(level) * TX.Space.s16)
                case .text:
                    text(line)
                }
            }
        }
        .font(TX.Typography.ui)
        .foregroundStyle(TX.Colors.textPrimary)
    }

    private func text(_ line: Line) -> Text { Text(line.text) }

    static func lines(of markdown: String) -> [Line] {
        markdown.components(separatedBy: "\n").compactMap { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, text != "---" else { return nil }
            if let heading = text.wholeMatch(of: /#{1,6}\s+(.+)/) { return Line(kind: .heading, text: inline(String(heading.1).replacingOccurrences(of: "**", with: ""))) }
            if let heading = text.wholeMatch(of: /\*\*([^*]+)\*\*:?/) { return Line(kind: .heading, text: inline(String(heading.1))) }
            if let item = text.wholeMatch(of: /[-*+•]\s+(.+)/) {
                let indent = line.prefix(while: \.isWhitespace).reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
                return Line(kind: .item(level: min(indent / 2, 3)), text: inline(String(item.1)))
            }
            return Line(kind: .text, text: inline(text))
        }
    }

    private static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
