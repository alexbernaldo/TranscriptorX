import SwiftUI

/// Pie de reproductor (spec 7.2): 56 pt (44 pt in short windows) on bg.surface with a top separator.
struct PlayerBar: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject private var playback = PlaybackController.shared
    @Environment(\.isCompactHeight) private var compact

    private var available: Bool { playback.hasMedia }

    var body: some View {
        VStack(spacing: 0) {
            TXSeparator()
            HStack(spacing: TX.Space.s8) {
                Button { togglePlay() } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(TX.Typography.uiSemibold)
                        .contentTransition(.symbolEffect(.replace))
                        // The triangle looks centred only when it is moved.
                        .offset(x: playback.isPlaying ? 0 : 1)
                }
                .buttonStyle(PlayButtonStyle())
                .disabled(!available)
                .help(playback.isPlaying ? TXL.t("player.pause.help", "Pausar (Espacio)") : TXL.t("player.play.help", "Reproducir (Espacio)"))
                .accessibilityLabel(playback.isPlaying ? TXL.t("player.pause", "Pausar") : TXL.t("player.play", "Reproducir"))

                Button { playback.skip(-5) } label: { Image(systemName: "gobackward.5") }
                    .buttonStyle(TXIconButtonStyle())
                    .disabled(!available)
                    .help(TXL.t("player.back.help", "Retroceder 5 s (←)"))
                    .accessibilityLabel(TXL.t("player.back", "Retroceder 5 segundos"))
                Button { playback.skip(5) } label: { Image(systemName: "goforward.5") }
                    .buttonStyle(TXIconButtonStyle())
                    .disabled(!available)
                    .help(TXL.t("player.forward.help", "Avanzar 5 s (→)"))
                    .accessibilityLabel(TXL.t("player.forward", "Avanzar 5 segundos"))

                if available {
                    PlayerPosition(editor: editor, runs: editor.turnRuns, marks: editor.turnMarks, playhead: playback.playhead, duration: playback.duration)
                    Text(TXFormat.timestamp(playback.duration, documentDuration: playback.duration))
                        .font(TX.Typography.playerTime)
                        .foregroundStyle(TX.Colors.textSecondary)
                        .accessibilityHidden(true)
                    Menu {
                        ForEach(PlaybackController.rates, id: \.self) { rate in
                            Button { playback.setRate(rate) } label: {
                                if rate == playback.rate { Label(rateLabel(rate), systemImage: "checkmark") } else { Text(rateLabel(rate)) }
                            }
                        }
                    } label: {
                        Text(rateLabel(playback.rate)).font(TX.Typography.secondaryMedium.digits)
                    }
                    .menuStyle(.borderlessButton)
                    .tint(TX.Colors.textPrimary)
                    .fixedSize()
                    .help(TXL.t("player.speed", "Velocidad de reproducción"))
                    .accessibilityLabel(TXL.f("player.speed.a11y", "Velocidad, %@", rateLabel(playback.rate)))
                } else {
                    Text(TXL.t("player.unavailable", "El audio original no está disponible"))
                        .font(TX.Typography.secondary)
                        .foregroundStyle(TX.Colors.textSecondary)
                        .help(playback.missingMediaPath ?? editor.document.sourceURL?.path ?? "")
                    Spacer()
                }
            }
            .padding(.horizontal, TX.Space.s16)
            .frame(height: compact ? TX.Size.playerBarCompact : TX.Size.playerBar)
            .background(TX.Colors.bgSurface)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TXL.t("region.player", "Reproductor"))
    }

    private func rateLabel(_ rate: Float) -> String {
        rate.formatted(.number.precision(.fractionLength(0...2)).locale(TXL.locale)) + "×"
    }

    private func togglePlay() {
        playback.togglePlayPause()
        // The play button reactivates following (spec 7.7).
        if playback.isPlaying { editor.resumeFollowing() }
    }
}

/// 32 pt circle that answers to the pointer.
private struct PlayButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        HoverTracking { hovering in
            configuration.label
                .foregroundStyle(isEnabled ? TX.Colors.textPrimary : TX.Colors.textDisabled)
                .frame(width: 32, height: 32)
                .background(Circle().fill(hovering && isEnabled ? TX.Colors.bgControlHover : TX.Colors.bgControl))
                .overlay(Circle().fill(configuration.isPressed ? TX.Colors.bgPressed : .clear))
                .contentShape(Circle())
        }
    }
}

/// The time and the map: the only part of the bar that is redrawn while the audio plays, when it can be noticed.
private struct PlayerPosition: View {
    /// Only for the actions and the label.
    let editor: DocumentEditor
    let runs: [TurnRun]
    let marks: TurnMapMarks
    @ObservedObject var playhead: Playhead
    let duration: TimeInterval

    var body: some View {
        // The total keeps the width, so the map does not move when the time grows.
        Text(TXFormat.timestamp(duration, documentDuration: duration))
            .hidden()
            .overlay(alignment: .trailing) {
                Text(TXFormat.timestamp(playhead.time, documentDuration: duration)).foregroundStyle(TX.Colors.textPrimary)
            }
            .font(TX.Typography.playerTime)
            .accessibilityHidden(true)
        TurnMapScrubber(runs: runs, marks: marks, current: playhead.time, duration: duration,
                        label: { editor.turnLabel(at: $0) }, onSeek: { editor.seek(to: $0) })
    }
}

// MARK: - Find and replace (40 / 76 pt, spec 7.9)

struct FindBar: View {
    @ObservedObject var editor: DocumentEditor
    @FocusState private var focus: Field?
    enum Field { case find, replace }

    var body: some View {
        let state = editor.find ?? .init()
        VStack(alignment: .leading, spacing: TX.Space.s8) {
            HStack(spacing: TX.Space.s8) {
                HStack(spacing: TX.Space.s8) {
                    Menu {
                        Toggle(TXL.t("find.caseSensitive", "Mayúsculas"), isOn: binding(\.caseSensitive))
                        Toggle(TXL.t("find.wholeWord", "Palabra completa"), isOn: binding(\.wholeWord))
                    } label: {
                        Image(systemName: "magnifyingglass").font(TX.Typography.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .tint(TX.Colors.textSecondary)
                    .fixedSize()
                    .help(TXL.t("find.options", "Opciones de búsqueda"))
                    .accessibilityLabel(TXL.t("find.options", "Opciones de búsqueda"))
                    TextField(TXL.t("find.placeholder", "Buscar"), text: binding(\.query))
                        .textFieldStyle(.plain)
                        .focused($focus, equals: .find)
                        .onSubmit { editor.stepMatch(NSEvent.modifierFlags.contains(.shift) ? -1 : 1) }
                        .onExitCommand { editor.closeFind() }
                        .accessibilityLabel(TXL.t("find.a11y", "Buscar en el documento"))
                }
                .txField()
                .frame(maxWidth: 280)
                Text(counter)
                    .font(TX.Typography.meta)
                    .foregroundStyle(TX.Colors.textSecondary)
                    .frame(minWidth: 60, alignment: .leading)
                Button { editor.stepMatch(-1) } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(TXIconButtonStyle(iconSize: 12))
                    .disabled(editor.matches.isEmpty)
                    .help(TXL.t("find.previous", "Anterior ⇧⌘G"))
                    .accessibilityLabel(TXL.t("find.previous.a11y", "Coincidencia anterior"))
                Button { editor.stepMatch(1) } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(TXIconButtonStyle(iconSize: 12))
                    .disabled(editor.matches.isEmpty)
                    .help(TXL.t("find.next", "Siguiente ⌘G"))
                    .accessibilityLabel(TXL.t("find.next.a11y", "Coincidencia siguiente"))
                Spacer()
                if !state.showReplace {
                    Button(TXL.t("find.replace", "Reemplazar")) { editor.find?.showReplace = true; focus = .replace }
                        .buttonStyle(TXBorderlessButtonStyle())
                }
                Button { editor.closeFind() } label: { Image(systemName: "xmark") }
                    .buttonStyle(TXIconButtonStyle(iconSize: 11))
                    .help(TXL.t("find.close", "Cerrar (Esc)"))
                    .accessibilityLabel(TXL.t("find.close.a11y", "Cerrar búsqueda"))
            }
            if state.showReplace {
                HStack(spacing: TX.Space.s8) {
                    TextField(TXL.t("find.replace.placeholder", "Reemplazar con"), text: binding(\.replacement))
                        .txField()
                        .frame(maxWidth: 280)
                        .focused($focus, equals: .replace)
                        .onExitCommand { editor.closeFind() }
                    Button(TXL.t("find.replaceOne", "Reemplazar")) { editor.replaceCurrent() }
                        .buttonStyle(TXSecondaryButtonStyle())
                        .disabled(editor.currentMatch == nil)
                    Button(TXL.t("find.replaceAll", "Reemplazar todo")) { editor.replaceAll() }
                        .buttonStyle(TXSecondaryButtonStyle())
                        .disabled(editor.matches.isEmpty)
                }
            }
        }
        .padding(.horizontal, TX.Space.s16)
        .padding(.vertical, TX.Space.s8)
        .frame(height: state.showReplace ? 76 : 40)
        .background(TX.Colors.bgSurface)
        .onAppear { focus = state.showReplace && !state.query.isEmpty ? .replace : .find }
        .txOnChange(of: editor.find?.showReplace ?? false) { show in if show { focus = .replace } }
    }

    private var counter: String {
        guard let f = editor.find, !f.query.isEmpty else { return "" }
        if editor.matches.isEmpty { return TXL.t("find.none", "Sin resultados") }
        return TXL.f("find.counter", "%d de %d", f.current + 1, editor.matches.count)
    }

    private func binding<T>(_ key: WritableKeyPath<DocumentEditor.FindState, T>) -> Binding<T> {
        Binding(get: { (editor.find ?? .init())[keyPath: key] },
                set: { if editor.find != nil { editor.find![keyPath: key] = $0 } })
    }
}
