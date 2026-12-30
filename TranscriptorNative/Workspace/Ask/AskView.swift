import SwiftUI

/// The questions of this session. They are not saved.
@MainActor
final class AskModel: ObservableObject {
    static let shared = AskModel()

    enum State: Equatable {
        case reading(Double), searching, writing
        case answered(HistoryAnswer)
        /// What was found, when no AI has answered.
        case found([PassageSearch.Found], note: String?)
        case nothing
        case failed(String)
    }

    struct Entry: Identifiable, Equatable {
        let id = UUID()
        let question: String
        var state: State
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var download: Double?
    @Published private(set) var downloadError: String?
    private var task: Task<Void, Never>?

    var isBusy: Bool { task != nil }

    func ask(_ question: String) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, task == nil else { return }
        let entry = Entry(question: question, state: .searching)
        entries.append(entry)
        task = Task {
            defer { task = nil }
            do {
                let found = try await PassageSearch.shared.find(question) { progress in
                    Task { @MainActor in self.set(progress < 1 ? .reading(progress) : .searching, of: entry.id) }
                }
                guard !found.isEmpty else { return finish(.nothing, of: entry.id) }
                let ai = AIController.shared
                guard ai.isReady, let client = await ai.readyClient() else {
                    return finish(.found(found, note: TXL.t("ask.noAI", "Sin una IA disponible, esto es lo que dice tu historial.")), of: entry.id)
                }
                set(.writing, of: entry.id)
                let answer = try? await HistoryAnswer.write(question, from: found, with: client)
                try Task.checkCancellation()
                finish(answer.map(State.answered) ?? .found(found, note: TXL.t("ask.unsure", "No hay una respuesta clara. Esto es lo más parecido.")), of: entry.id)
            } catch is CancellationError {
                entries.removeAll { $0.id == entry.id }
            } catch {
                finish(.failed(error.localizedDescription), of: entry.id)
            }
        }
    }

    func stop() { task?.cancel() }

    func clear() {
        stop()
        entries = []
    }

    private func set(_ state: State, of id: UUID) {
        // The news of the reading can arrive after the answer.
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        switch entries[index].state {
        case .reading, .searching: entries[index].state = state
        default: break
        }
    }

    private func finish(_ state: State, of id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].state = state
    }

    func downloadModel() {
        guard download == nil else { return }
        (download, downloadError) = (0, nil)
        Task {
            do {
                try await TextEmbedder.shared.download { progress in Task { @MainActor in if self.download != nil { self.download = progress } } }
            } catch { downloadError = error.localizedDescription }
            download = nil
        }
    }
}

struct AskView: View {
    @ObservedObject private var model = AskModel.shared
    @ObservedObject private var ai = AIController.shared
    @EnvironmentObject var workspace: WorkspaceState
    @State private var question = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: TX.Space.s24) {
                        header
                        ForEach(model.entries) { entry in EntryView(entry: entry).id(entry.id) }
                        if needsMeaning { meaning }
                    }
                    .frame(maxWidth: 720, alignment: .leading)
                    .padding(TX.Space.s32)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: model.entries) { if let last = model.entries.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            TXSeparator()
            QwenChatNotice(isNeeded: !question.isEmpty || ai.availability.isMissing)
                .frame(maxWidth: 720)
                .padding([.horizontal, .top], TX.Space.s16)
            HStack(alignment: .bottom, spacing: TX.Space.s8) {
                ChatField(text: $question, placeholder: TXL.t("ask.placeholder", "Pregunta algo sobre todas tus grabaciones")) {
                    model.ask(question)
                    question = ""
                }
                .disabled(model.isBusy)
                if model.isBusy {
                    Button { model.stop() } label: { Image(systemName: "stop.circle") }
                        .buttonStyle(TXIconButtonStyle())
                        .help(TXL.t("ai.stop", "Detener"))
                        .accessibilityLabel(TXL.t("ai.stop", "Detener"))
                }
            }
            .frame(maxWidth: 720)
            .padding(TX.Space.s16)
        }
        .background(TX.Colors.bgWindow)
        .onAppear { if ai.availability == .checking { ai.check() } }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: TX.Space.s8) {
            HStack {
                Text(TXL.t("ask.title", "Preguntar al historial")).txStyle(TX.Typography.documentTitle).foregroundStyle(TX.Colors.textPrimary)
                Spacer()
                if !model.entries.isEmpty {
                    Button(TXL.t("ask.clear", "Borrar preguntas")) { model.clear() }.buttonStyle(TXBorderlessButtonStyle())
                }
            }
            Text(TXL.t("ask.help", "La respuesta dice en qué grabación y en qué minuto se dijo cada cosa. Las preguntas no se guardan."))
                .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
            ProcessingLine(work: .ai, place: ai.place)
            CloudPermissionNotice()
            if model.entries.isEmpty { examples.padding(.top, TX.Space.s16) }
        }
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: TX.Space.s4) {
            Text(TXL.t("ask.examples", "Por ejemplo")).font(TX.Typography.uiMedium).foregroundStyle(TX.Colors.textPrimary)
            ForEach([
                TXL.t("ask.example.decisions", "¿Qué se decidió en la última reunión?"),
                TXL.t("ask.example.tasks", "¿Quién quedó en enviar algo?"),
                TXL.t("ask.example.dates", "¿Qué fechas de entrega se han dicho?"),
            ], id: \.self) { example in
                Button(example) { model.ask(example) }
                    .buttonStyle(TXBorderlessButtonStyle())
                    .padding(.leading, -6)
            }
        }
    }

    /// The last answer was not clear: with the model of meanings it can be.
    private var needsMeaning: Bool {
        guard TextEmbedder.isSupported, !TextEmbedder.isDownloaded else { return false }
        switch model.entries.last?.state {
        case .found, .nothing: return true
        default: return false
        }
    }

    /// Without the model it looks for the words; with it, for what they mean.
    private var meaning: some View {
        VStack(alignment: .leading, spacing: TX.Space.s8) {
            Text(TXL.f("ask.model", "Ahora busca las mismas palabras. Con el modelo de significado (%@) encuentra también lo que se dijo de otra forma o en otro idioma.", TXFormat.bytes(TextEmbedder.downloadSize)))
                .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textPrimary).fixedSize(horizontal: false, vertical: true)
            if let progress = model.download {
                TXProgressLine(kind: .determinate(progress))
            } else {
                Button(TXL.t("model.download", "Descargar")) { model.downloadModel() }.buttonStyle(TXSecondaryButtonStyle(size: .small))
            }
            if let error = model.downloadError { Text(error).font(TX.Typography.secondary).foregroundStyle(TX.Colors.error) }
        }
        .padding(TX.Space.s16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TX.Colors.bgSurface, in: RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous))
    }
}

private struct EntryView: View {
    let entry: AskModel.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s16) {
            Text(entry.question).font(TX.Typography.uiSemibold).foregroundStyle(TX.Colors.textPrimary).textSelection(.enabled)
            switch entry.state {
            case .reading(let progress):
                note(TXL.t("ask.reading", "Leyendo las grabaciones nuevas…"))
                TXProgressLine(kind: .determinate(progress))
            case .searching:
                note(TXL.t("ask.searching", "Buscando…"))
            case .writing:
                note(TXL.t("ask.writing", "Escribiendo la respuesta…"))
                WaitingReason()
                WaitingFragments()
            case .answered(let answer):
                Text(answer.text).font(TX.Typography.ui).lineSpacing(5).foregroundStyle(TX.Colors.textPrimary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(answer.sources.enumerated()), id: \.element.id) { SourceRow(number: $0 + 1, source: $1) }
            case .found(let found, let text):
                if let text { note(text) }
                ForEach(found) { SourceRow(number: nil, source: $0) }
            case .nothing:
                note(TXL.t("ask.nothing", "No he encontrado nada sobre eso en tus grabaciones."))
            case .failed(let message):
                Text(message).font(TX.Typography.secondary).foregroundStyle(TX.Colors.error)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
    }
}

/// «[1] Reunión del lunes · 12:04» and what is said there. A click goes to that moment.
private struct SourceRow: View {
    let number: Int?
    let source: PassageSearch.Found
    @State private var hovering = false

    var body: some View {
        Button {
            WorkspaceState.shared.open(document: source.passage.document)
            // The document has to be on the screen to scroll to it.
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                DocumentSessions.shared.session(for: source.passage.document)?.editor.show(time: source.passage.time)
            }
        } label: {
            VStack(alignment: .leading, spacing: TX.Space.s4) {
                Text((number.map { "[\($0)] " } ?? "") + source.title + " · " + TXFormat.timestamp(source.passage.time, documentDuration: source.duration))
                    .font(TX.Typography.uiMedium).foregroundStyle(TX.Colors.textPrimary).lineLimit(1)
                Text(source.passage.text.replacingOccurrences(of: "\n", with: " "))
                    .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary).lineLimit(2).multilineTextAlignment(.leading)
            }
            .padding(TX.Space.s16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovering ? TX.Colors.bgControl : TX.Colors.bgSurface, in: RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
        }
        .buttonStyle(.plain)
        .help(TXL.t("ask.open", "Abrir la grabación en este momento"))
    }
}
