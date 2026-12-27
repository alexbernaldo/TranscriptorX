import SwiftUI
import AppKit

/// Inicio (spec 6.2, 6.3): one zone to start. With files added, their list takes the place of the zone, the options
/// appear below and «Transcribir» is the main button.
struct HomeView: View {
    @EnvironmentObject var workspace: WorkspaceState
    @ObservedObject private var jobs = JobManager.shared
    @StateObject private var quick = QuickSettingsModel(syncsWithDefaults: true)
    @StateObject private var modifiers = ModifierKeys()
    @Environment(\.isDropTargeted) private var isDropTargeted
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedChip: UUID?
    @FocusState private var focus: Field?

    enum Field { case chooseFiles, chips }

    private var chips: [ImportChip] { workspace.importChips }
    private var transcribable: [ImportChip] { chips.filter(\.isTranscribable) }
    private var waitingAhead: Int { jobs.activeCount }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: TX.Space.s24) {
                    if chips.isEmpty { dropZone } else { chipList(isNarrow: geometry.size.width < Self.columnWidth) }
                    if !chips.isEmpty {
                        VStack(spacing: TX.Space.s24) {
                            QuickSettingsRow(model: quick)
                            OptionList(model: quick)
                        }
                        .transition(.opacity)
                    }
                }
                .animation(TX.Motion.respecting(reduceMotion, TX.Motion.enter(0.2)), value: chips.isEmpty)
                // Narrower when the work area is (720 pt window: 440 pt).
                .frame(width: min(Self.columnWidth, max(0, geometry.size.width - 2 * TX.Space.s24)))
                .padding(.top, max(TX.Space.s24, (geometry.size.height - contentHeight) * 0.4))
                .padding(.bottom, TX.Space.s24)
                .frame(maxWidth: .infinity)
            }
        }
        .background(TX.Colors.bgWindow)
        .onAppear { focus = chips.isEmpty ? .chooseFiles : .chips }
        .onKeyDown(active: !chips.isEmpty && focus == .chips) { event in handleChipKey(event) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TXL.t("region.home", "Nueva transcripción"))
    }

    private static let columnWidth: CGFloat = 560
    private static let zoneHeight: CGFloat = 220
    private var contentHeight: CGFloat { chips.isEmpty ? Self.zoneHeight : 520 }

    // MARK: Import zone: everything that starts a transcription

    private var dropZone: some View {
        VStack(spacing: TX.Space.s8) {
            HomeMark().frame(width: 40, height: 40)
            Text(TXL.t("home.drop.title", "Arrastra audio o vídeo aquí"))
                .txStyle(TX.Typography.sectionTitle)
                .foregroundStyle(TX.Colors.textPrimary)
            Text(TXL.t("home.drop.subtitle", "MP3, M4A, WAV, MP4, MOV y más"))
                .font(TX.Typography.secondary)
                .foregroundStyle(TX.Colors.textSecondary)
            entryButtons.padding(.top, TX.Space.s16)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.zoneHeight)
        .background(DropZoneOutline(isTargeted: isDropTargeted))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TXL.t("home.drop.title", "Arrastra audio o vídeo aquí"))
    }

    private var entryButtons: some View {
        HStack(spacing: TX.Space.s8) {
            Button(TXL.t("home.chooseFiles", "Elegir archivos…")) { ImportActions.chooseFiles() }
                .buttonStyle(TXPrimaryButtonStyle(size: .large))
                .focused($focus, equals: .chooseFiles)
                .help(TXL.t("home.chooseFiles.help", "Elegir archivos… ⌘O"))
            Button(TXL.t("home.pasteLink", "Pegar enlace…")) {
                workspace.sheet = .url(prefill: nil, fromScheme: false, jobId: nil)
            }
            .buttonStyle(TXSecondaryButtonStyle(size: .large))
            .help(TXL.t("home.pasteLink.help", "Pegar enlace… ⇧⌘L"))
            HomeRecordButton()
        }
    }

    // MARK: Files, in the place of the zone (44 pt rows, scroll from 5)

    private func chipList(isNarrow: Bool) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(chips) { chip in
                        ChipRow(chip: chip, isSelected: selectedChip == chip.id, context: context(of: chip), settings: quick.settings,
                                isNarrow: isNarrow, useInAll: transcribable.count > 1 ? { useInAll(chip.id) } : nil) {
                            remove(chip.id)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { selectedChip = chip.id; focus = .chips }
                        .accessibilityAction { selectedChip = chip.id }
                        .onDrag { NSItemProvider(object: chip.id.uuidString as NSString) }
                        .onDrop(of: [.text], delegate: ChipDropDelegate(target: chip.id))
                    }
                }
                .padding(TX.Space.s8)
            }
            .frame(height: min(CGFloat(chips.count) * TX.Size.compactBar, 5 * TX.Size.compactBar) + 2 * TX.Space.s8)
            .focusable()
            .txCustomFocusRing()
            .focused($focus, equals: .chips)
            .accessibilityLabel(TXL.t("home.chips.a11y", "Archivos para transcribir"))
            chipActions.padding([.horizontal, .bottom], TX.Space.s16)
        }
        .background(DropZoneOutline(isTargeted: isDropTargeted, isDashed: false))
    }

    private var chipActions: some View {
        HStack(spacing: TX.Space.s4) {
            Button(TXL.t("home.addMore", "Añadir más…")) { ImportActions.chooseFiles() }
                .buttonStyle(TXBorderlessButtonStyle())
            Button(TXL.t("home.clear", "Vaciar")) { workspace.importChips.removeAll() }
                .buttonStyle(TXBorderlessButtonStyle(tint: TX.Colors.textSecondary))
                .help(TXL.t("home.clear.help", "Quita todas las fichas; no borra nada del disco"))
            Spacer()
            Button(primaryTitle) { transcribe(atFront: modifiers.option) }
                .buttonStyle(TXPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(transcribable.isEmpty)
        }
    }

    private var primaryTitle: String {
        if modifiers.option && waitingAhead > 0 { return TXL.t("home.transcribeFirst", "Transcribir antes que los demás") }
        if waitingAhead > 0 { return TXL.f("home.addToQueue", "Añadir a la cola · %d delante", waitingAhead) }
        if transcribable.count == 1 { return TXL.t("home.transcribe", "Transcribir") }
        return TXL.f("home.transcribeMany", "Transcribir %d archivos", transcribable.count)
    }

    // MARK: Actions

    private func transcribe(atFront: Bool) {
        var settings = quick.settings
        let preset = quick.presetTitle
        workspace.transcribeImports(atFront: atFront) { chip in
            settings.context = chip.writtenContext
            return jobs.enqueue(fileURL: chip.url, fileName: chip.name, fileDuration: chip.duration, settings: settings, source: .file,
                         presetName: preset, atFront: atFront, userInitiated: true)
        }
        quick.settings.speakerCount = nil
    }

    private func context(of chip: ImportChip) -> Binding<String> {
        Binding(get: { workspace.importChips.first { $0.id == chip.id }?.context ?? "" }, set: { text in
            if let index = workspace.importChips.firstIndex(where: { $0.id == chip.id }) { workspace.importChips[index].context = text }
        })
    }

    private func useInAll(_ id: UUID) {
        guard let text = chips.first(where: { $0.id == id })?.context else { return }
        for index in workspace.importChips.indices { workspace.importChips[index].context = text }
    }

    private func remove(_ id: UUID) {
        workspace.importChips.removeAll { $0.id == id }
        if selectedChip == id { selectedChip = nil }
    }

    /// ⌫ removes the selected chip; ⌘↑/⌘↓ moves it.
    private func handleChipKey(_ event: NSEvent) -> Bool {
        guard let id = selectedChip, let i = chips.firstIndex(where: { $0.id == id }) else { return false }
        switch (event.keyCode, event.txModifiers) {
        case (KeyCode.delete, []), (KeyCode.forwardDelete, []):
            remove(id); return true
        case (KeyCode.up, .command) where i > 0:
            workspace.importChips.swapAt(i, i - 1); return true
        case (KeyCode.down, .command) where i < chips.count - 1:
            workspace.importChips.swapAt(i, i + 1); return true
        case (KeyCode.up, []):
            selectedChip = chips[max(0, i - 1)].id; return true
        case (KeyCode.down, []):
            selectedChip = chips[min(chips.count - 1, i + 1)].id; return true
        default:
            return false
        }
    }
}

/// Grabar: the only one in the window. The first time it asks for the source in a popover
/// hanging from it; the sources stay in Ajustes › Grabación and in the context menu.
private struct HomeRecordButton: View {
    @ObservedObject private var workspace = WorkspaceState.shared
    @ObservedObject private var recording = RecordingController.shared

    var body: some View {
        Button { recording.primaryAction() } label: {
            HStack(spacing: TX.Space.s8) {
                Circle().fill(TX.Colors.record).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(TXL.t("record.button", "Grabar"))
            }
        }
        .buttonStyle(TXSecondaryButtonStyle(size: .large))
        .help(TXL.t("record.help", "Grabar"))
        .contextMenu {
            Button(TXL.t("record.sources.menu", "Fuentes de grabación…")) { workspace.showRecordPopover = true }
        }
        // At the side there is room for its height, which changes with each source: below, macOS moved it.
        .popover(isPresented: $workspace.showRecordPopover, arrowEdge: .trailing) {
            RecordPopover()
        }
    }
}

private struct DropZoneOutline: View {
    let isTargeted: Bool
    var isDashed = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: TX.Radius.dropZone, style: .continuous)
        ZStack {
            shape.fill(isTargeted ? TX.Colors.bgHover : (isDashed ? .clear : TX.Colors.bgSurface))
            if isDashed { shape.strokeBorder(TX.Colors.borderStrong, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])).opacity(isTargeted ? 0 : 1) }
            shape.strokeBorder(TX.Colors.accentFill, lineWidth: 2).opacity(isTargeted ? 1 : 0)
        }
        .animation(TX.Motion.dropTarget, value: isTargeted)
    }
}

private struct ChipRow: View {
    let chip: ImportChip
    let isSelected: Bool
    @Binding var context: String
    let settings: TranscriptionSettings
    let isNarrow: Bool
    let useInAll: (() -> Void)?
    let onRemove: () -> Void
    @State private var hovering = false
    @State private var showDetails = false

    var body: some View {
        HStack(spacing: TX.Space.s8) {
            Image(systemName: chip.typeSymbol)
                .font(TX.Typography.ui)
                .foregroundStyle(TX.Colors.textSecondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: TX.Space.s4) {
                Text(chip.name)
                    .font(TX.Typography.uiMedium)
                    .foregroundStyle(TX.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if case .unreadable(let details) = chip.state {
                    HStack(spacing: TX.Space.s8) {
                        Text(TXL.t("chip.unreadable", "No se puede abrir este archivo"))
                            .font(TX.Typography.secondary)
                            .foregroundStyle(TX.Colors.error)
                        if details != nil {
                            Button(TXL.t("common.viewDetails", "Ver detalles")) { showDetails.toggle() }
                                .buttonStyle(TXBorderlessButtonStyle())
                                .popover(isPresented: $showDetails) {
                                    Text(details ?? "")
                                        .font(TX.Typography.technical)
                                        .textSelection(.enabled)
                                        .padding(TX.Space.s16)
                                        .frame(width: 320, alignment: .leading)
                                }
                        }
                    }
                } else if let written = chip.writtenContext {
                    Text(written.replacingOccurrences(of: "\n", with: " "))
                        .font(TX.Typography.secondary)
                        .foregroundStyle(TX.Colors.textSecondary)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
            }
            Spacer(minLength: 8)
            switch chip.state {
            case .reading:
                ProgressView().controlSize(.mini).accessibilityLabel(TXL.t("chip.reading", "Leyendo duración"))
            case .ready:
                if let d = chip.duration {
                    Text(TXFormat.clock(d))
                        .font(TX.Typography.technical)
                        .foregroundStyle(TX.Colors.textSecondary)
                }
            default:
                EmptyView()
            }
            if chip.size > 0 {
                Text(TXFormat.bytes(chip.size))
                    .font(TX.Typography.meta)
                    .foregroundStyle(TX.Colors.textTertiary)
            }
            if chip.isTranscribable {
                ContextButton(context: $context, audioName: chip.name, settings: settings, isShort: isNarrow, useInAll: useInAll)
                    .fixedSize()
            }
            Button(action: onRemove) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(TXIconButtonStyle(iconSize: 13))
                .help(TXL.t("chip.remove", "Quitar"))
                .accessibilityLabel(TXL.f("chip.remove.a11y", "Quitar %@", chip.name))
        }
        .padding(.horizontal, TX.Space.s8)
        .frame(height: TX.Size.compactBar)
        .background(
            RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous)
                .fill(isSelected ? TX.Colors.selectionRow : (hovering ? TX.Colors.bgHover : .clear))
        )
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
    }
}

private struct ChipDropDelegate: DropDelegate {
    let target: UUID
    func performDrop(info: DropInfo) -> Bool {
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let raw = object as? String, let source = UUID(uuidString: raw) else { return }
            DispatchQueue.main.async {
                let ws = WorkspaceState.shared
                guard let from = ws.importChips.firstIndex(where: { $0.id == source }),
                      let to = ws.importChips.firstIndex(where: { $0.id == target }), from != to else { return }
                let chip = ws.importChips.remove(at: from)
                ws.importChips.insert(chip, at: to)
            }
        }
        return true
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
}

/// Live modifier state (⌥ changes «Transcribir» to «Transcribir antes que los demás»).
@MainActor
final class ModifierKeys: ObservableObject {
    @Published private(set) var option = false
    private var monitor: Any?

    init() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.option = event.modifierFlags.contains(.option)
            return event
        }
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}
