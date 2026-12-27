import SwiftUI

/// «¿Quién es quién?»: hear each voice and write whose it is.
struct WhoIsWho: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject private var playback = PlaybackController.shared
    @State private var names: [Int: String] = [:]
    @State private var heard: (speaker: Int, piece: Int)?
    @State private var remembers = KnownVoices.isOn
    @FocusState private var focus: Int?

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: TX.Space.s24) {
                        Text(TXL.t("who.title", "¿Quién es quién?"))
                            .txStyle(TX.Typography.sectionTitle)
                            .foregroundStyle(TX.Colors.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(editor.speakers, id: \.self) { person($0).id($0) }
                    }
                    .padding(TX.Space.s16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .txOnChange(of: focus) { speaker in if let speaker { proxy.scrollTo(speaker) } }
            }
            TXSeparator()
            footer
        }
        .onAppear {
            names = Dictionary(uniqueKeysWithValues: editor.speakers.map { ($0, editor.document.speakerNames?["\($0)"] ?? "") })
            focus = editor.speakers.first { names[$0]?.isEmpty ?? true } ?? editor.speakers.first
        }
        .onDisappear { if heard != nil { playback.pause() } }
        .onExitCommand { editor.isNaming = false }
    }

    private func person(_ speaker: Int) -> some View {
        let stats = editor.speakerStats[speaker] ?? .init()
        let isSounding = heard?.speaker == speaker && playback.isPlaying
        return VStack(alignment: .leading, spacing: TX.Space.s8) {
            HStack(spacing: TX.Space.s8) {
                SpeakerMark(index: speaker, size: 10)
                Text(TXFormat.shortDuration(stats.seconds))
                    .font(TX.Typography.secondary)
                    .foregroundStyle(TX.Colors.textSecondary)
                Spacer(minLength: 0)
                Button { listen(to: speaker) } label: {
                    Label(isSounding ? TXL.t("who.stop", "Parar") : TXL.t("who.listen", "Escuchar"), systemImage: isSounding ? "stop.fill" : "play.fill")
                }
                .buttonStyle(TXBorderlessButtonStyle())
                .disabled(!playback.hasMedia)
                .help(playback.hasMedia ? TXL.t("who.listen.help", "Cada vez suena otro trozo de esta voz") : TXL.t("who.noAudio", "Esta transcripción no tiene audio"))
                .accessibilityLabel(TXL.f("who.listen.a11y", "Escuchar a %@", editor.speakerName(speaker)))
            }
            TextField(TXL.f("speaker.default", "Hablante %d", speaker + 1), text: Binding(get: { names[speaker] ?? "" }, set: { names[speaker] = $0 }))
                .txField()
                .focused($focus, equals: speaker)
                .onSubmit { next(after: speaker) }
                .accessibilityLabel(TXL.f("who.name.a11y", "Nombre del hablante %d", speaker + 1))
            suggestions(for: speaker)
        }
    }

    @ViewBuilder private func suggestions(for speaker: Int) -> some View {
        let typed = names[speaker] ?? ""
        let others = Set(names.filter { $0.key != speaker }.values.filter { !$0.isEmpty })
        // Of what is typed, only where it is being typed.
        let found = typed.isEmpty || focus == speaker ? editor.nameSuggestions(for: speaker, typed: typed, taken: others) : []
        if !found.isEmpty {
            FlowLayout(spacing: TX.Space.s4) {
                ForEach(found, id: \.self) { name in
                    Button(name) { names[speaker] = name; next(after: speaker) }
                        .buttonStyle(TXSecondaryButtonStyle(size: .small))
                        .accessibilityLabel(TXL.f("who.suggestion.a11y", "Es %@", name))
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: TX.Space.s16) {
            if editor.hasAudio {
                Toggle(TXL.t("who.remember", "Reconocer estas voces en otras grabaciones"), isOn: $remembers)
                    .toggleStyle(.checkbox)
                    .font(TX.Typography.secondary)
                    .help(TXL.t("voices.learn.help", "Para reconocer a estas personas en otra grabación. Se quedan en este Mac."))
            }
            HStack(spacing: TX.Space.s8) {
                Spacer(minLength: 0)
                Button(TXL.t("common.cancel", "Cancelar")) { editor.isNaming = false }.buttonStyle(TXSecondaryButtonStyle())
                Button(TXL.t("who.save", "Guardar nombres"), action: save).buttonStyle(TXPrimaryButtonStyle())
            }
        }
        .padding(TX.Space.s16)
    }

    /// Each time another piece, from the longest to the shortest.
    private func listen(to speaker: Int) {
        if heard?.speaker == speaker, playback.isPlaying { return playback.pause() }
        let pieces = editor.pieces(of: speaker)
        guard !pieces.isEmpty else { return }
        let piece = heard?.speaker == speaker ? ((heard?.piece ?? -1) + 1) % pieces.count : 0
        heard = (speaker, piece)
        playback.play(pieces[piece])
    }

    private func next(after speaker: Int) {
        guard let index = editor.speakers.firstIndex(of: speaker) else { return }
        let others = editor.speakers[(index + 1)...] + editor.speakers[..<index]
        if let empty = others.first(where: { names[$0]?.isEmpty ?? true }) { focus = empty } else { save() }
    }

    private func save() {
        if editor.hasAudio { UserDefaults.standard.set(remembers, forKey: KnownVoices.key) }
        editor.nameSpeakers(names)
        editor.isNaming = false
        if remembers, editor.canLearnVoices { editor.learnVoices(isAsked: false) }
    }
}

/// «Separar las voces», when the app has heard one person too many or too few.
struct SeparateVoicesMenu: View {
    @ObservedObject var editor: DocumentEditor
    let title: String

    var body: some View {
        if let done = editor.separation {
            HStack(spacing: TX.Space.s8) {
                TXProgressLine(kind: .determinate(done)).frame(maxWidth: .infinity)
                Button(TXL.t("ai.stop", "Detener")) { editor.stopSeparating() }.buttonStyle(TXBorderlessButtonStyle())
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(TXL.t("speakers.separating", "Separando las voces"))
        } else if editor.canSeparateVoices {
            Menu(title) {
                Button(TXL.t("speakers.count.auto", "Detectar cuántas")) { editor.separateVoices(count: nil) }
                Divider()
                ForEach(SpeakerCountPicker.counts, id: \.self) { count in
                    Button(SpeakerCountPicker.title(count)) { editor.separateVoices(count: count) }
                }
            }
            .fixedSize()
            .help(TXL.t("speakers.separate.help", "Escucha otra vez la grabación. Los nombres que ya has puesto se quedan."))
        }
    }
}
