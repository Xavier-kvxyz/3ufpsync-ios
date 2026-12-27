import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var model: InstallViewModel
    @Binding var selectedTab: AppTab
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("authProvider") private var authProvider = "threeu"
    @State private var sourceCredential = ""
    @State private var showPairingImporter = false
    @State private var showClearConfirmation = false

    var body: some View {
        NavigationStack {
            Form {
                aboutSection
                languageSection
                credentialSection
                authProviderSection
                pairingSection
                authorizationSection
                loopbackSection
                logSection
            }
            .navigationTitle(L("è®¾ç½®"))
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showPairingImporter) {
                DocumentPickerView(types: [.propertyList, .xml, .data],
                                   allowsMultipleSelection: false,
                                   asCopy: true,
                                   onPick: { urls in
                                       showPairingImporter = false
                                       if let url = urls.first { model.importPairing(from: url) }
                                   },
                                   onCancel: { showPairingImporter = false })
            }
            .alert(L("å¯¼å¥å¤±è´¥"), isPresented: importErrorBinding) {
                Button(L("å¥½"), role: .cancel) { model.importError = nil }
            } message: {
                Text(model.importError ?? "")
            }
            .alert(L("æ¸é¤éå¯¹è®°å½ï¼"), isPresented: $showClearConfirmation) {
                Button(L("æ¸é¤éå¯¹è®°å½"), role: .destructive) {
                    model.wireless.reset()
                    model.clearPairing()
                }
                Button(L("åæ¶"), role: .cancel) { }
            } message: {
                Text(L("æ¸é¤åéè¦éæ°éå¯¹æè½å®è£åºç¨ã"))
            }
            .task { sourceCredential = CredentialStore.load() }
            .onChange(of: sourceCredential) { newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    CredentialStore.delete()
                } else if sourceCredentialIsValid {
                    CredentialStore.save(trimmed)
                }
            }
        }
    }

    // MARK: - Reauthorization

    private var authorizationSection: some View {
        Section {
            LabeledContent(L("ææç¶æ")) {
                HStack(spacing: 6) {
                    if model.isReauthorizing {
                        ProgressView()
                            .controlSize(.mini)
                            .accessibilityHidden(true)
                    }
                    Label(model.authorizationStatusTitle,
                          systemImage: model.authorizationStatusSymbol)
                        .font(.rowDetail)
                        .foregroundStyle(model.authorizationStatusTint)
                }
            }
            if let detail = model.authorizationDetail {
                Text(detail)
                    .font(.rowCaption)
                    .foregroundStyle(.secondary)
            }
            Text(LD("èªå¨æ£æµè®¾å¤ææï¼å·²ææä¼ç´æ¥è·³è¿å¨çº¿è®¤è¯ï¼æ´æ¢éå¯¹æä»¶ãå¸è½½æéè£ App ä¸ä¼æ¸é¤ææç¶æåé¦æ¬¡æææ¶é´ã"))
                .font(.rowCaption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                selectedTab = .install
                model.reauthorize()
            } label: {
                settingsRow(symbol: "checkmark.shield",
                            tint: Theme.accent,
                            title: L("éæ°ææ"),
                            subtitle: model.isInstalling
                                ? L("å½åæä»»å¡è¿è¡ä¸­")
                                : L("éæ°åå¥ 3u / FairPlay è®¾å¤ææï¼ä¸å®è£åºç¨ï¼"))
            }
            .buttonStyle(.plain)
            .disabled(model.isInstalling || !model.hasPairing)
            .accessibilityHint(L("éæ°æ§è¡ step2ãATC åæ­¥å step3ï¼å°è®¾å¤ææåå¥ FairPlay keybag"))
        } header: {
            Text(L("è®¾å¤ææ"))
        } footer: {
            Text(L("æ­£å¸¸å®è£æ¶ä¼èªå¨å®æææãæ®ééå¯ãç³»ç»æ´æ°ãå¸è½½éè£ App ä¸ä¼æ¸é¤ææï¼æ¹æè®¾å¤ãæ¢å¤åºåææ¢å¤ç³»ç»å¤ä»½åï¼éè¦å¨è¿ééæ°ææä¸æ¬¡ã"))
        }
    }

    // MARK: - Language

    private var languageSection: some View {
        Section {
            Picker(L("è¯­è¨"), selection: $appLanguage) {
                ForEach(L10n.supported, id: \.code) { item in
                    Text(item.code == "system" ? L("è·éç³»ç»") : item.name).tag(item.code)
                }
            }
            .pickerStyle(.menu)
        } header: {
            Text(L("è¯­è¨"))
        } footer: {
            Text(L("è·éç³»ç»ä¼æ ¹æ®è®¾å¤è¯­è¨èªå¨éæ©"))
        }
    }

    // MARK: - Source credential

    private var credentialSection: some View {
        Section {
            LabeledContent(L("æº FairPlay å­è¯")) {
                SecureField(L("32 ä½åå­è¿å¶"), text: $sourceCredential)
                    .keyboardType(.asciiCapable)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.trailing)
                    .font(.technical)
            }
            if !sourceCredentialIsValid {
                Label(L("å­è¯éä¸º 32 ä½åå­è¿å¶ã"), systemImage: "exclamationmark.triangle.fill")
                    .font(.rowCaption)
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text(L("æºå­è¯"))
        } footer: {
            Text(L("å¯éãä»ç¨äºè§£å¼é c1f2 å å¯ç SINFï¼çç©ºæ¶åªå°è¯ c1f2ãä»ä¿å­å¨æ¬æºã"))
        }
    }

    private var sourceCredentialIsValid: Bool {
        let value = sourceCredential.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return true }
        return value.count == 32 && value.allSatisfy { $0.isHexDigit }
    }

    // MARK: - Authorization service

    private var authProviderSection: some View {
        Section {
            Picker(LD("æææå¡"), selection: $authProvider) {
                Text(LD("3uToolsï¼c1f2 åï¼")).tag("threeu")
                Text(LD("i4ï¼a775 åï¼")).tag("i4")
            }
            .pickerStyle(.menu)
            .onChange(of: authProvider) { _ in
                model.reloadAuthorization()
            }
        } header: {
            Text(LD("æææå¡"))
        } footer: {
            Text(LD("3uTools ä½¿ç¨ a2-s.3u.com ä¸ c1f2 è´¦æ·ï¼i4 ä½¿ç¨ a2-s.i4.cn ä¸ a775 è´¦æ·ãæå¨å¯¼å¥ç c1f2/a775 IPA ä¼èªå¨è½¬æ¢å°å½åç®æ è´¦æ·ï¼å¶ä»è´¦æ·å å¯çåå§åéè¦å¡«åæºå­è¯ã"))
        }
    }

    // MARK: - Pairing

    private var pairingSection: some View {
        Section {
            wirelessRow

            Button {
                showPairingImporter = true
            } label: {
                settingsRow(symbol: "doc.badge.plus",
                            tint: Theme.accent,
                            title: L("å¯¼å¥éå¯¹æä»¶"),
                            subtitle: pairingImportSubtitle)
            }
            .buttonStyle(.plain)
            .disabled(model.isInstalling)
            .accessibilityHint(L("ä»âæä»¶âApp éæ©è¿ç¨éå¯¹æä¼ ç»éå¯¹æä»¶"))

            if model.hasPairing {
                LabeledContent(L("éå¯¹ç±»å")) {
                    Text(model.pairingKind?.displayName ?? L("å·²éå¯¹"))
                        .foregroundStyle(.primary)
                }
                LabeledContent(L("éå¯¹æ¥æº")) {
                    Text(model.pairingName ?? L("éå¯¹è®°å½"))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                Button(role: .destructive) {
                    showClearConfirmation = true
                } label: {
                    Label(L("æ¸é¤éå¯¹è®°å½"), systemImage: "trash")
                        .foregroundStyle(Theme.danger)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .disabled(model.isInstalling)
            } else {
                LabeledContent(L("å½åéå¯¹")) {
                    Text(L("æªéå¯¹"))
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(L("éå¯¹"))
        } footer: {
            Text(L("éå¯¹è®°å½åªä¿å­å¨æ¬æºå¹¶æé¤å¨å¤ä»½ä¹å¤ãæ çº¿éå¯¹ä»æ¯æ iOS 27 ç³»ç»ã"))
        }
    }

    @ViewBuilder
    private var wirelessRow: some View {
        if !WirelessPairing.isSupported {
            settingsRow(symbol: "wifi.slash",
                        tint: Color.secondary,
                        title: L("æ çº¿éå¯¹ä¸å¯ç¨"),
                        subtitle: String(format: L("æ çº¿éå¯¹åªæ¯æ iOS 27 ç³»ç»ï¼å½åç³»ç»æ¯ %@ï¼è¯·æ¹ç¨å¯¼å¥éå¯¹æä»¶"), WirelessPairing.systemVersionText))
        } else if model.wireless.isRunning {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    ProgressView()
                        .frame(width: 29, height: 29)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("æ­£å¨ç­å¾è®¾å¤è¿æ¥"))
                            .font(.rowTitleMedium)
                        Text(String(format: L("æå¼ è®¾ç½® â éç§ä¸å®å¨æ§ â å¼åèæ¨¡å¼ï¼ç¹ã%@ãéå¯¹ï¼éå¯¹ç ä¹ä¼æ¾ç¤ºå¨çµå¨å²ã"), WirelessPairing.displayName))
                            .font(.rowCaption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let pin = model.wireless.pin {
                    HStack(alignment: .firstTextBaseline) {
                        Text(L("éå¯¹ç "))
                            .font(.rowCaption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(pin)
                            .font(.pinCode)
                            .contentTransition(.numericText())
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.field, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(String(format: L("éå¯¹ç  %@"), pin.map { String($0) }.joined(separator: " ")))
                }
                Button(role: .destructive) {
                    model.wireless.cancel()
                } label: {
                    Label(L("åæ¶éå¯¹"), systemImage: "xmark.circle")
                        .foregroundStyle(Theme.danger)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
            }
            .padding(.vertical, 2)
        } else {
            Button {
                model.wireless.start()
            } label: {
                settingsRow(symbol: "wifi",
                            tint: Theme.accent,
                            title: model.hasPairing ? L("éæ°æ çº¿éå¯¹") : L("å¼å§æ çº¿éå¯¹"),
                            subtitle: wirelessSubtitle)
            }
            .buttonStyle(.plain)
            .disabled(model.isInstalling)
            .accessibilityHint(L("åå¸æ¬æºéå¯¹æå¡ï¼ç¶åå¨ç³»ç»è®¾ç½®çå¼åèæ¨¡å¼éç¡®è®¤éå¯¹"))
        }
    }

    private var wirelessSubtitle: String {
        switch model.wireless.phase {
        case .paired:
            return L("æ çº¿éå¯¹å®æï¼éå¯¹è®°å½å·²ä¿å­ã")
        case .failed(let message):
            return String(format: L("ä¸æ¬¡å¤±è´¥ï¼%@ãç¹æéè¯ã"), message)
        case .idle, .advertising:
            return L("ææºä¸æ¬æºéå¯¹ï¼æ éçµèæéå¯¹æä»¶ï¼iOS 27ï¼ã")
        }
    }

    private var pairingImportSubtitle: String {
        if model.hasPairing { return model.pairingDetail }
        return L("ä»âæä»¶âApp éæ©è¿ç¨éå¯¹æä¼ ç»éå¯¹æä»¶")
    }

    // MARK: - Loopback

    private var loopbackSection: some View {
        Section {
            Toggle(isOn: model.loopback.enabledBinding) {
                Label(L("åç½®åç¯"), systemImage: "dot.radiowaves.left.and.right")
                    .font(.rowTitle)
            }
            .tint(Theme.accent)
            .disabled(!model.loopback.isAvailable || model.loopback.isBusy)
            .accessibilityHint(L("å¼å¯åç± App èªå¸¦é§éæ 10.7.0.1 åå°å°æ¬æº"))

            if let error = model.loopback.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.rowCaption)
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text(L("åç¯"))
        } footer: {
            Text(L("åç½®åç¯éè¦å®è£åç­¾ååå« Network Extension æéï¼packet-tunnel-provider ä¸ allow-vpnï¼ãå¦æå½åç­¾åæ²¡æè¿äºæéï¼è¯·å³é­åç½®åç¯å¹¶æ¹ç¨ LocalDevVPN ç­å¤é¨åç¯ Appã"))
        }
    }

    // MARK: - Log and About

    private var logSection: some View {
        Section {
            NavigationLink {
                LogView(model: model)
            } label: {
                settingsRow(symbol: "text.page",
                            tint: Theme.accent,
                            title: L("å®è£æ¥å¿"),
                            subtitle: logSubtitle)
            }
        } header: {
            Text(L("æ¥å¿"))
        } footer: {
            Text(L("å¯æ¥çå®æ´æ¥å¿ãå¤å¶å¨ææå¯¼åº txtï¼å¯¼åºåå®¹åå« App çæ¬ãç³»ç»çæ¬ãè®¾å¤åå·ãéå¯¹æ¹å¼ä¸é§ééç½®ã"))
        }
    }

    private var logSubtitle: String {
        model.logLines.isEmpty ? L("ææ æ¥å¿") : String(format: L("%d è¡ Â· æ¥çãå¤å¶æå¯¼åº txt"), model.logLines.count)
    }

    private var aboutSection: some View {
        Section {
            LabeledContent(L("åºç¨")) {
                Text(model.appDisplayName)
                    .foregroundStyle(.primary)
            }
            LabeledContent(L("çæ¬")) {
                Text(model.appVersionText)
                    .font(.technical)
                    .foregroundStyle(.secondary)
            }
            LabeledContent(L("ç³»ç»è¦æ±")) {
                Text(LD("iOS 16.1 ææ´é«çæ¬"))
                    .foregroundStyle(.secondary)
            }
            LabeledContent(L("ä½è")) {
                Text("soci-art")
                    .foregroundStyle(.secondary)
            }
            Link(destination: URL(string: "https://github.com/soci-art/3uFPSync-iOS")!) {
                HStack(spacing: 6) {
                    Text(L("é¡¹ç®ä»åº"))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Text("soci-art/3uFPSync-iOS")
                        .foregroundStyle(.secondary)
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel(L("é¡¹ç®ä»åº soci-art/3uFPSync-iOSï¼ç¹å»æå¼ GitHub"))
            Link(destination: URL(string: "https://github.com/khanhduytran0/3uFPSync")!) {
                HStack(spacing: 6) {
                    Text(L("ä¸æ¸¸é¡¹ç®"))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Text("khanhduytran0/3uFPSync")
                        .foregroundStyle(.secondary)
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel(L("ä¸æ¸¸é¡¹ç® khanhduytran0/3uFPSyncï¼ç¹å»æå¼ GitHub"))
        } header: {
            Text(L("å³äº"))
        } footer: {
            Text(L("3uFPSync-iOS æ¯è®¾å¤ç«¯åºç¨å®è£å¨ï¼éå¯¹è®°å½ä¸å®è£æ¥å¿åªä¿å­å¨æ¬æºã"))
        }
    }

    // MARK: - Helpers

    private func settingsRow(symbol: String, tint: Color, title: String, subtitle: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            IconTile(symbol: symbol, tint: tint, side: 29)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.rowTitle)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.rowCaption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var importErrorBinding: Binding<Bool> {
        Binding(get: { model.importError != nil },
                set: { if !$0 { model.importError = nil } })
    }
}

// MARK: - Log detail

struct LogView: View {
    @ObservedObject var model: InstallViewModel
    @State private var exportURL: URL?
    @State private var copiedCount = 0
    @State private var showCopiedTip = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if model.logLines.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "text.page")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text(L("ææ æ¥å¿"))
                        .font(.headline)
                    Text(L("å¼å§ä¸æ¬¡å®è£åï¼è¿éä¼æ¾ç¤ºå®æ´è¿ç¨ã"))
                        .font(.rowCaption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(model.logText)
                            .font(.logLine)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                            .id("log-end")
                    }
                    .onChange(of: model.logLines.count) { _ in
                        if reduceMotion {
                            proxy.scrollTo("log-end", anchor: .bottom)
                        } else {
                            withAnimation(.smooth(duration: 0.2)) {
                                proxy.scrollTo("log-end", anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
        .background(InstallerBackground())
        .navigationTitle(L("å®è£æ¥å¿"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    model.copyLog()
                    copiedCount += 1
                    showCopiedTip = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        showCopiedTip = false
                    }
                } label: {
                    Label(showCopiedTip ? L("å·²å¤å¶") : L("å¤å¶"),
                          systemImage: showCopiedTip ? "checkmark" : "doc.on.doc")
                }
                .disabled(model.logLines.isEmpty)
                .accessibilityLabel(showCopiedTip ? L("å·²å¤å¶æ¥å¿") : L("å¤å¶æ¥å¿"))

                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label(L("å¯¼åº"), systemImage: "square.and.arrow.up")
                    }
                    .disabled(model.logLines.isEmpty)
                    .accessibilityLabel(L("å¯¼åºæ¥å¿"))
                }
            }
        }
        .onAppear { exportURL = model.exportLogFileURL() }
        .onChange(of: model.logLines.count) { _ in
            exportURL = model.exportLogFileURL()
        }
    }
}
