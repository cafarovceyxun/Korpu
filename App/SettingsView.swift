import ServiceManagement
import SwiftUI

enum SMSettings { static func open() { SMAppService.openSystemSettingsLoginItems() } }

struct SettingsView: View {
    @EnvironmentObject var session: Session
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var helper = HelperService.isReady
    @State private var error: String?

    private var waiting: Bool { HelperService.service.status == .requiresApproval }

    private func install() {
        do { try HelperService.ensure(); error = nil }
        catch is HelperService.NeedsApproval { error = "Açılan siyahıda Körpü-nü aktiv edin."; SMSettings.open() }
        catch { self.error = error.localizedDescription }
        helper = HelperService.isReady
    }

    var body: some View {
        Form {
            Section("Açılış") {
                Toggle("Mac açılanda Körpü-nü aç", isOn: $atLogin)
                    .onChange(of: atLogin) { _, on in
                        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister(); error = nil }
                        catch { self.error = error.localizedDescription }
                    }
                Toggle("Körpü açılanda dərhal qoş", isOn: $session.settings.connectOnLaunch)
            }
            Section("Bağlantı") {
                Toggle("Seçilmiş server işləməsə, digərini sına", isOn: $session.settings.failover)
                Toggle("Bağlantı qırılanda bildiriş göstər", isOn: $session.settings.notify)
            }
            Section {
                TextField("VPN-siz saytlar", text: $session.settings.directText, prompt: Text("Məsələn: bank.az"), axis: .vertical).lineLimit(2...5)
            } header: { Text("VPN-dən kənar") } footer: {
                Text("Bu saytlar birbaşa açılır, bank və dövlət saytları üçün lazım ola bilər. Bütün .az saytları üçün «az» yazın. Növbəti qoşulmadan işləyir.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Bütün trafik rejimi") {
                LabeledContent("Sistem xidməti", value: helper ? "Aktivdir" : waiting ? "İcazə gözləyir" : "Quraşdırılmayıb")
                HStack {
                    // Xidmət qeydiyyata düşməyənə qədər Sistem Ayarlarında Körpü görünmür.
                    if !helper { Button(waiting ? "İcazə ver…" : "Quraşdır…", action: install) }
                    if helper {
                        Button("Xidməti sil") {
                            HelperService.service.unregister { e in
                                Task { @MainActor in error = e?.localizedDescription; helper = HelperService.isReady }
                            }
                        }
                        .disabled(session.isBusy)
                    }
                }
            }
            Section("Terminal") {
                Text("«Brauzer və proqramlar» rejimində Terminal-ı da VPN-dən keçirmək üçün bu əmri orada yapışdırın.")
                    .foregroundStyle(.secondary)
                Button("Əmri kopyala") {
                    let p = NSPasteboard.general; p.clearContents()
                    p.setString("export http_proxy=http://127.0.0.1:\(Ports.proxy) https_proxy=http://127.0.0.1:\(Ports.proxy)", forType: .string)
                }
            }
            if let error { Text(error).foregroundStyle(Color.upload) }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            helper = HelperService.isReady
            if helper { error = nil }
        }
    }
}
