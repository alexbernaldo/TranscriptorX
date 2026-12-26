import QuickLookThumbnailing
import SwiftUI

/// The start of the file, made with the same code that writes it.
struct ExportPreview: View {
    let document: Transcription?
    let kind: ExportKind
    let options: ExportKindOptions
    let language: String?
    /// Changing options quickly makes only the last preview.
    private static let delay: Duration = .milliseconds(150)
    @State private var content = Content.loading

    enum Content {
        case loading
        case text(String)
        case picture(NSImage)
        case parts([String])
        case failed(String)
    }

    private struct Request: Equatable {
        let document: UUID?
        let kind: ExportKind
        let options: ExportKindOptions
        let language: String?
    }

    var body: some View {
        Group {
            switch content {
            case .loading:
                ProgressView().controlSize(.small)
            case .text(let text):
                ScrollView {
                    Text(text)
                        .font(TX.Typography.technical)
                        .foregroundStyle(TX.Colors.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(TX.Space.s12)
                }
            case .picture(let image):
                ScrollView {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .overlay(Rectangle().strokeBorder(TX.Colors.border, lineWidth: 1))
                        .padding(TX.Space.s12)
                }
            case .parts(let parts):
                VStack(alignment: .leading, spacing: TX.Space.s8) {
                    ForEach(parts, id: \.self) { Text($0).font(TX.Typography.ui).foregroundStyle(TX.Colors.textPrimary) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(TX.Space.s12)
            case .failed(let message):
                Text(message).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary).padding(TX.Space.s12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous).fill(TX.Colors.bgWindow))
        .overlay(RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous).strokeBorder(TX.Colors.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TXL.t("export.preview", "Vista previa"))
        .task(id: Request(document: document?.id, kind: kind, options: options, language: language)) {
            guard let document else { return }
            try? await Task.sleep(for: Self.delay)
            guard !Task.isCancelled else { return }
            let result = await ExportPreviewMaker.preview(of: document, kind: kind, options: options, language: language)
            if !Task.isCancelled { content = result }
        }
    }
}

@MainActor
enum ExportPreviewMaker {
    private static let segments = 12
    private static let characters = 1500
    private static let page = CGSize(width: 420, height: 594)

    static func preview(of document: Transcription, kind: ExportKind, options: ExportKindOptions, language: String?) async -> ExportPreview.Content {
        if kind == .project { return .parts(parts(of: document)) }
        do {
            let data = try await ExportEngine.data(for: start(of: document, favoritesOnly: options.favoritesOnly), kind: kind,
                                                   options: options, textLanguage: language)
            guard kind.isPage else { return .text(String(decoding: data, as: UTF8.self)) }
            return try await .picture(firstPage(data, extension: kind.fileExtension))
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Enough to see how it looks, so a long document is as quick as a short one.
    static func start(of document: Transcription, favoritesOnly: Bool) -> Transcription {
        var start = document
        let shown = (document.segments ?? []).filter { !$0.isDeleted && (!favoritesOnly || $0.isFavorite) }.prefix(segments)
        if document.segments != nil { start.segments = Array(shown) }
        start.text = shown.isEmpty ? String(document.text.prefix(characters)) : shown.map(\.text).joined(separator: " ")
        start.fullTextTranslations = document.fullTextTranslations?.mapValues { String($0.prefix(characters)) }
        return start
    }

    private static func firstPage(_ data: Data, extension name: String) async throws -> NSImage {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(name)")
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let request = QLThumbnailGenerator.Request(fileAt: file, size: page, scale: 2, representationTypes: .thumbnail)
        return try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    }

    private static func parts(of document: Transcription) -> [String] {
        var parts = [TXL.t("export.project.document", "Transcripción, hablantes y favoritos")]
        if let audio = document.sourceURL, audio.isFileURL, let size = try? audio.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            parts.append(TXL.f("export.project.audio", "Audio · %@", TXFormat.bytes(Int64(size))))
        } else {
            parts.append(TXL.t("export.project.noAudio", "Sin audio: no se guardó con esta transcripción"))
        }
        return parts
    }
}
