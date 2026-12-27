import SwiftUI

/// Language of an audio: a menu with the usual ones, and a list with a search field for the rest.
struct SpokenLanguagePicker: View {
    /// What the menu offers besides the languages: «Detectar automáticamente», for example.
    struct Extra: Identifiable {
        let id: String
        let title: String

        static var auto: Extra { Extra(id: "auto", title: TXFormat.languageName("auto")) }
    }

    @Binding var selection: String
    var extras: [Extra] = [.auto]
    /// Instead of the name of the selected language.
    var title: String?
    /// Languages used before that are not among the usual ones, the last one first.
    @AppStorage("language.recent") private var recent = ""
    @State private var showsAll = false

    private var others: [String] {
        let used = recent.split(separator: ",").map(String.init)
        return ([selection] + used).reduce(into: []) { codes, code in
            guard SpokenLanguages.language(code) != nil, !SpokenLanguages.common.contains(code), !codes.contains(code) else { return }
            codes.append(code)
        }
    }

    private var name: String {
        title ?? extras.first { $0.id == selection }?.title ?? TXFormat.languageName(selection)
    }

    var body: some View {
        Menu(name) {
            ForEach(extras) { option($0.id, $0.title) }
            Divider()
            ForEach(SpokenLanguages.common, id: \.self) { option($0, TXFormat.languageName($0)) }
            if !others.isEmpty {
                Divider()
                ForEach(others, id: \.self) { option($0, TXFormat.languageName($0)) }
            }
            Divider()
            Button(TXL.t("language.all", "Todos los idiomas…")) { showsAll = true }
        }
        .fixedSize()
        .popover(isPresented: $showsAll, arrowEdge: .bottom) {
            SpokenLanguageList(selection: selection) { choose($0); showsAll = false }
        }
    }

    private func option(_ code: String, _ name: String) -> some View {
        Toggle(name, isOn: Binding(get: { selection == code }, set: { _ in choose(code) }))
    }

    private func choose(_ code: String) {
        selection = code
        guard SpokenLanguages.language(code) != nil, !SpokenLanguages.common.contains(code) else { return }
        recent = ([code] + recent.split(separator: ",").map(String.init).filter { $0 != code }).prefix(4).joined(separator: ",")
    }
}

/// Every language, by name. Typing looks in its name in Spanish, in English and in itself.
struct SpokenLanguageList: View {
    let selection: String
    let choose: (String) -> Void
    @State private var search = ""
    @State private var highlighted: String?
    @FocusState private var isSearching: Bool

    private var languages: [SpokenLanguage] {
        search.trimmingCharacters(in: .whitespaces).isEmpty
            ? SpokenLanguages.sorted(in: TXL.locale) : SpokenLanguages.search(search, in: TXL.locale)
    }

    var body: some View {
        let languages = languages
        VStack(spacing: 0) {
            TextField(TXL.t("language.search", "Buscar un idioma"), text: $search)
                .txField()
                .focused($isSearching)
                .padding(TX.Space.s16)
            TXSeparator()
            if languages.isEmpty {
                Text(TXL.t("language.search.empty", "Ningún idioma se llama así"))
                    .font(TX.Typography.ui).foregroundStyle(TX.Colors.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list(languages)
            }
        }
        .frame(width: 320, height: 380)
        .onAppear { isSearching = true }
        .txOnChange(of: search) { _ in highlighted = search.isEmpty ? nil : self.languages.first?.code }
        .onKeyDown(active: true, allowTextInput: true) { event in
            switch event.keyCode {
            case KeyCode.down: move(1)
            case KeyCode.up: move(-1)
            case KeyCode.returnKey, KeyCode.enter:
                guard let highlighted else { return false }
                choose(highlighted)
            default: return false
            }
            return true
        }
    }

    private func list(_ languages: [SpokenLanguage]) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(languages) { language in
                        SpokenLanguageRow(
                            language: language, isSelected: language.code == selection, isHighlighted: language.code == highlighted
                        ) { choose(language.code) }
                    }
                }
                .padding(TX.Space.s4)
            }
            .onAppear { scroll.scrollTo(selection, anchor: .center) }
            .txOnChange(of: highlighted) { if let code = $0 { scroll.scrollTo(code) } }
        }
    }

    private func move(_ step: Int) {
        let languages = languages
        guard !languages.isEmpty else { return }
        let current = languages.firstIndex { $0.code == (highlighted ?? selection) }
        highlighted = languages[current.map { min(max($0 + step, 0), languages.count - 1) } ?? 0].code
    }
}

private struct SpokenLanguageRow: View {
    let language: SpokenLanguage
    let isSelected: Bool
    let isHighlighted: Bool
    let choose: () -> Void
    @State private var isHovered = false

    /// What to know before choosing it.
    private var note: String? {
        guard language.whisperCode == nil else { return nil }
        let model = ModelCatalog.formattedName(for: OmnilingualEngine.modelId)
        return language.isMeasured ? model : TXL.f("language.unmeasured", "%@ · sin medir", model)
    }

    var body: some View {
        Button(action: choose) {
            HStack(spacing: TX.Space.s8) {
                Image(systemName: "checkmark")
                    .font(TX.Typography.secondary)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
                Text(TXFormat.languageName(language.code)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: TX.Space.s8)
                if let note {
                    Text(note).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary).fixedSize()
                }
            }
            .font(TX.Typography.ui)
            .foregroundStyle(TX.Colors.textPrimary)
            .padding(.horizontal, TX.Space.s8)
            .frame(maxWidth: .infinity, minHeight: TX.Size.control)
            .background(RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous).fill(
                isHighlighted ? TX.Colors.selectionRow : isHovered ? TX.Colors.bgHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
