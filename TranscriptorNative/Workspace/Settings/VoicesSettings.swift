import SwiftUI

/// The voices that the app recognises: turning it on, who is saved and how to delete them.
struct VoicesSettings: View {
    @ObservedObject private var voices = KnownVoices.shared
    @AppStorage(KnownVoices.key) private var isOn = false
    @AppStorage(SpokenNames.key) private var putsSpokenNames = true
    @State private var toForget: KnownVoices.Person?
    @State private var asksToForgetEveryone = false

    var body: some View {
        SettingsGroup(
            title: TXL.t("voices.title", "Voces"),
            footer: TXL.t("voices.footer", "La app guarda cómo suena cada persona a la que pones nombre en una grabación con su audio. Es un dato personal: pregúntale antes. Se queda en este Mac, no va en lo que exportas y lo borras aquí.")
        ) {
            SettingsRow(
                label: TXL.t("names.spoken.toggle", "Poner los nombres que se dicen"),
                help: TXL.t("names.spoken.toggle.help", "Si alguien se presenta o lo llaman por su nombre, la app se lo pone. Funciona en español e inglés. En las reuniones separa las voces de los demás, y eso tarda un poco más.")
            ) {
                Toggle("", isOn: $putsSpokenNames).toggleStyle(.switch).labelsHidden()
            }
            SettingsRow(
                label: TXL.t("voices.toggle", "Reconocer a personas de otras grabaciones"),
                help: TXL.t("voices.toggle.help", "Propone su nombre cuando vuelven a hablar. Nunca lo pone sin preguntarte.")
            ) {
                Toggle("", isOn: $isOn).toggleStyle(.switch).labelsHidden()
            }
            ForEach(voices.people) { person in
                SettingsRow(label: person.name, help: TXL.n("voices.recordings", "%d grabación", "%d grabaciones", person.prints.count)) {
                    Button(TXL.t("models.delete.menu", "Eliminar…")) { toForget = person }
                        .buttonStyle(TXSecondaryButtonStyle(size: .small))
                        .accessibilityLabel(TXL.f("voices.delete.a11y", "Eliminar la voz de %@", person.name))
                }
            }
            if voices.people.count > 1 {
                Button(TXL.t("voices.deleteAll", "Eliminar todas las voces…")) { asksToForgetEveryone = true }
                    .buttonStyle(TXSecondaryButtonStyle(size: .small, destructive: true))
            }
        }
        .alert(
            TXL.f("voices.delete.title", "¿Eliminar la voz de %@?", toForget?.name ?? ""),
            isPresented: Binding(get: { toForget != nil }, set: { if !$0 { toForget = nil } }), presenting: toForget
        ) { person in
            Button(TXL.t("common.delete", "Eliminar"), role: .destructive) { voices.forget(person) }
            Button(TXL.t("common.cancel", "Cancelar"), role: .cancel) {}
        } message: { _ in
            Text(TXL.t("voices.delete.text", "La app dejará de reconocerla. Los nombres de tus documentos no cambian."))
        }
        .alert(TXL.t("voices.deleteAll.title", "¿Eliminar todas las voces?"), isPresented: $asksToForgetEveryone) {
            Button(TXL.t("common.delete", "Eliminar"), role: .destructive) { voices.forgetEveryone() }
            Button(TXL.t("common.cancel", "Cancelar"), role: .cancel) {}
        } message: {
            Text(TXL.t("voices.deleteAll.text", "La app dejará de reconocer a estas personas. Los nombres de tus documentos no cambian."))
        }
    }
}
