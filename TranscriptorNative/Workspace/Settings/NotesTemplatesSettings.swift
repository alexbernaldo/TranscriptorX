import SwiftUI

/// The templates of the user. The ones of the app cannot be changed.
struct NotesTemplatesSettings: View {
    @State private var templates = NotesTemplate.own

    var body: some View {
        SettingsGroup(
            title: TXL.t("notes.templates", "Plantillas de apuntes"),
            footer: TXL.t("notes.templates.footer", "Además de Reunión, Clase y Entrevista. Escribe qué quieres que busque, un apartado en cada línea.")
        ) {
            ForEach($templates) { $template in
                HStack(alignment: .top, spacing: TX.Space.s8) {
                    TextField("", text: $template.name, prompt: Text(TXL.t("notes.template.name", "Nombre")))
                        .textFieldStyle(.roundedBorder).labelsHidden().frame(width: 140)
                        .accessibilityLabel(TXL.t("notes.template.name", "Nombre"))
                    TextField("", text: Binding(
                        get: { template.sections.joined(separator: "\n") },
                        set: { template.sections = $0.components(separatedBy: "\n").prefix(8).map { $0 } }),
                              prompt: Text(TXL.t("notes.template.sections", "Riesgos\nPresupuesto")), axis: .vertical)
                        .textFieldStyle(.roundedBorder).labelsHidden().lineLimit(2...8)
                        .accessibilityLabel(TXL.t("notes.template.sections.a11y", "Apartados"))
                    Button { templates.removeAll { $0.id == template.id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(TXIconButtonStyle(iconSize: 12))
                        .help(TXL.t("notes.template.delete", "Eliminar plantilla"))
                        .accessibilityLabel(TXL.t("notes.template.delete", "Eliminar plantilla"))
                }
            }
            Button(TXL.t("notes.template.add", "Añadir plantilla")) { templates.append(NotesTemplate(name: "", sections: [])) }
                .buttonStyle(TXSecondaryButtonStyle(size: .small))
        }
        .onChange(of: templates) {
            NotesTemplate.own = templates.map { template in
                var template = template
                template.sections = template.sections.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                return template
            }
        }
    }
}
