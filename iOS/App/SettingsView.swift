import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var session: Session

    var body: some View {
        Form {
            Section("Bağlantı") {
                Toggle("Körpü açılanda dərhal qoş", isOn: $session.settings.connectOnLaunch)
                Toggle("Seçilmiş server işləməsə, digərini sına", isOn: $session.settings.failover)
                Toggle("Bağlantı qırılanda bildiriş göstər", isOn: $session.settings.notify)
            }
            Section {
                TextField("Məsələn: bank.az", text: $session.settings.directText, axis: .vertical).lineLimit(2...5)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            } header: { Text("VPN-siz saytlar") } footer: {
                Text("Bu saytlar birbaşa açılır, bank və dövlət saytları üçün lazım ola bilər. Bütün .az saytları üçün «az» yazın. Növbəti qoşulmadan işləyir.")
            }
            Section {
                LabeledContent("Versiya", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                Link("Mənbə kodu (GPL-3.0)", destination: URL(string: "https://github.com/cafarovceyxun/Korpu")!)
                Link("Xray-core 26.9.9 (MPL-2.0)", destination: URL(string: "https://github.com/XTLS/Xray-core/tree/v26.9.9")!)
            }
        }
        .navigationTitle("Ayarlar")
    }
}
