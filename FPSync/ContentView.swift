import SwiftUI
import UniformTypeIdentifiers

enum AppTab: Hashable {
    case install
    case settings
}

struct ContentView: View {
    @StateObject private var model = InstallViewModel()
    @State private var selectedTab: AppTab = .install
    @AppStorage("appLanguage") private var appLanguage = "system"
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $selectedTab) {
            InstallView(model: model, selectedTab: $selectedTab)
                .tabItem { Label(L("å®è£"), systemImage: "arrow.down.app") }
                .tag(AppTab.install)
            SettingsView(model: model, selectedTab: $selectedTab)
                .tabItem { Label(L("è®¾ç½®"), systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .tint(Theme.accent)
        .id(appLanguage)
        .environment(\.locale, L10n.locale)
        .environment(\.layoutDirection, L10n.isRTL ? .rightToLeft : .leftToRight)
        .task { model.loopback.startMonitoring() }
        .onOpenURL { url in
            selectedTab = .install
            if url.isFileURL {
                model.importIPAs(from: [url])
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                model.reloadImportedIPAs()
            }
        }
    }
}

// MARK: - Install tab

struct InstallView: View {
    @ObservedObject var model: InstallViewModel
    @Binding var selectedTab: AppTab
    @State private var showIPAImporter = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    statusCard
                    if model.wireless.isRunning && !model.isInstalling {
                        pairingCodeCard
                    }
                    if !model.hasPairing && !model.isInstalling {
                        pairingGuidancePanel
                    }
                    if model.requiresRemotePairing && !model.isInstalling {
                        legacyPairingPanel
                    }
                    contentAfterStatus
                    footerNote
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 32)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .background(InstallerBackground())
            .navigationTitle(L("å®è£"))
            .navigationBarTitleDisplayMode(.large)
            .refreshable {
                model.loopback.refresh()
            }
            .sheet(isPresented: $showIPAImporter) {
                DocumentPickerView(types: ipaContentTypes,
                                   allowsMultipleSelection: true,
                                   asCopy: true,
                                   onPick: { urls in
                                       showIPAImporter = false
                                       model.importIPAs(from: urls)
                                   },
                                   onCancel: { showIPAImporter = false })
            }
            .alert(L("éæ© IPA å¤±è´¥"), isPresented: selectionErrorBinding) {
                Button(L("å¥½"), role: .cancel) { model.selectionError = nil }
            } message: {
                Text(model.selectionError ?? "")
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: model.isInstalling)
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: model.report?.installed)
        }
    }

    /// iOS has no built-in public UTType that document pickers accept for
    /// `.ipa`; declare one on the fly (same approach TrollStore uses) so the
    /// Files picker enables IPA files instead of graying them out.
    private var ipaContentTypes: [UTType] {
        var types: [UTType] = []
        if let ipa = UTType(filenameExtension: "ipa", conformingTo: .data) {
            types.append(ipa)
        }
        if let tipa = UTType(filenameExtension: "tipa", conformingTo: .data) {
            types.append(tipa)
        }
        types.append(.data)
        return types
    }

    // MARK: Status

    private var statusCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.accent.opacity(0.15))
                        Image(systemName: "arrow.down.app.fill")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                    }
                    .frame(width: 52, height: 52)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.appDisplayName)
                            .font(.appName)
                        Text(L("è®¾å¤åºç¨å®è£å¨"))
                            .font(.cardBody)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        pairingChip
                        directChip
                        loopbackChip
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        pairingChip
                        directChip
                        loopbackChip
                    }
                }

                Text(model.directGuidance)
                    .font(.rowCaption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()

                loopbackControl
            }
        }
    }

    @ViewBuilder
    private var loopbackControl: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) {
                loopbackLabel
                HStack(spacing: 10) {
                    if model.loopback.isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityHidden(true)
                    }
                    loopbackToggle
                }
            }
        } else {
            HStack(alignment: .center, spacing: 12) {
                loopbackLabel
                Spacer(minLength: 8)
                if model.loopback.isBusy {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                }
                loopbackToggle
            }
        }
    }

    private var loopbackLabel: some View {
        HStack(alignment: .center, spacing: 12) {
            IconTile(symbol: "dot.radiowaves.left.and.right",
                     tint: model.loopback.isOn ? Theme.accent : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("åç½®åç¯"))
                    .font(.rowTitleMedium)
                Text(loopbackGuidance)
                    .font(.rowCaption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var loopbackToggle: some View {
        Toggle(L("åç½®åç¯"), isOn: model.loopback.enabledBinding)
            .labelsHidden()
            .tint(Theme.accent)
            .disabled(!model.loopback.isAvailable || model.loopback.isBusy)
            .accessibilityHint(L("å¼å¯åç± App èªå¸¦é§éæ 10.7.0.1 åå°å°æ¬æº"))
    }

    private var pairingChip: some View {
        StatusChip(text: model.hasPairing
                    ? String(format: L("å·²éå¯¹ Â· %@"), model.pairingKind?.displayName ?? "")
                    : L("æªéå¯¹"),
                   symbol: model.hasPairing ? "key.fill" : "key",
                   tint: model.hasPairing ? Theme.accent : Color.secondary)
    }

    private var directChip: some View {
        StatusChip(text: model.directStatusText,
                   symbol: model.isDirectReady ? "wifi" : "wifi.slash",
                   tint: model.isDirectReady ? Theme.accent : Color.secondary)
    }

    /// Tunnel status is detected by probing the peer port, so it reflects
    /// built-in loopback, LocalDevVPN or any other external loopback alike.
    private var loopbackChip: some View {
        StatusChip(text: model.loopback.tunnelStatusTitle,
                   symbol: model.loopback.tunnelStatusSymbol,
                   tint: model.loopback.tunnelStatusTint)
    }

    private var loopbackGuidance: String {
        if model.isDirectReady {
            return LD("å VPN ç´è¿å·²å°±ç»ªï¼éå¸¸ä¸éè¦å¼å¯åç½®åç¯ï¼éè¦åç¯è·¯çº¿æ¶åæå¼ã")
        }
        let lb = model.loopback
        guard lb.isAvailable else {
            return L("æ­¤æå»ºæ²¡æåç½®åç¯æ©å±ï¼è¯·ä½¿ç¨ LocalDevVPN ç­å¤é¨åç¯ã")
        }
        if let error = lb.lastError { return error }
        if lb.isConnected { return L("10.7.0.1 å·²åå°å°æ¬æºï¼æ éåå¼å¤é¨åç¯ Appã") }
        if lb.isBusy { return L("æ­£å¨å»ºç«é§éï¼é¦æ¬¡ä½¿ç¨éè¦å¨ç³»ç»å¼¹çªéåè®¸ VPN éç½®ã") }
        return L("å¼å¯åç± App èªå¸¦é§éæ¥ç®¡ 10.7.0.1ï¼ä¹å¯ä»¥ç»§ç»­ä½¿ç¨å¤é¨åç¯ Appã")
    }

    private var pairingGuidancePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            NoticePanel(symbol: "key",
                        title: L("å°æªéå¯¹"),
                        message: L("å®è£åéè¦éå¯¹è®°å½ãåå¾âè®¾ç½®âå®ææ çº¿éå¯¹ï¼iOS 27ï¼ï¼æå¯¼å¥éå¯¹æä»¶ã"),
                        tint: Theme.warning)
            SecondaryActionButton(title: L("åå¾è®¾ç½®"), systemImage: "gearshape") {
                selectedTab = .settings
            }
        }
    }

    private var legacyPairingPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            NoticePanel(symbol: "key",
                        title: L("å½åæ¯ä¼ ç»éå¯¹"),
                        message: L("å®æ´å®è£æµç¨éè¦è¿ç¨éå¯¹è®°å½ï¼æ çº¿éå¯¹æè¿ç¨éå¯¹æä»¶ï¼ï¼è¯·å¨âè®¾ç½®âééæ°éå¯¹ã"),
                        tint: Theme.warning)
            SecondaryActionButton(title: L("åå¾è®¾ç½®"), systemImage: "gearshape") {
                selectedTab = .settings
            }
        }
    }

    // MARK: Pairing code

    private var pairingCodeCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    IconTile(symbol: "wifi", side: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("æ çº¿éå¯¹"))
                            .font(.cardTitle)
                        Text(L("æ­£å¨ç­å¾è®¾å¤è¿æ¥"))
                            .font(.cardBody)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                if let pin = model.wireless.pin {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("éå¯¹ç "))
                            .font(.rowCaption)
                            .foregroundStyle(.secondary)
                        Text(pin)
                            .font(.system(size: 42, weight: .bold, design: .monospaced))
                            .tracking(4)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .textSelection(.enabled)
                            .accessibilityLabel(String(format: L("éå¯¹ç  %@"),
                                                       pin.map { String($0) }.joined(separator: " ")))
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.field, in: RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous))
                    Text(String(format: L("æå¼ è®¾ç½® â éç§ä¸å®å¨æ§ â å¼åèæ¨¡å¼ï¼ç¹ã%@ãéå¯¹ï¼éå¯¹ç ä¹ä¼æ¾ç¤ºå¨çµå¨å²ã"),
                                WirelessPairing.displayName))
                        .font(.rowCaption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityHidden(true)
                        Text(L("æ­£å¨çæéå¯¹ç â¦"))
                            .font(.rowCaption)
                            .foregroundStyle(.secondary)
                    }
                }
                SecondaryActionButton(title: L("åæ¶éå¯¹"),
                                      systemImage: "xmark.circle",
                                      tint: Theme.danger) {
                    model.wireless.cancel()
                }
            }
        }
    }

    // MARK: Body after status

    private var installFailed: Bool {
        model.installError != nil && !model.isInstalling
    }

    @ViewBuilder
    private var contentAfterStatus: some View {
        if model.isInstalling || (installFailed && model.activeStage != nil) {
            activityCard
        } else if model.isBatchResult {
            batchSummaryCard
        } else if let report = model.report, report.installed {
            successCard(report)
        } else {
            if let error = model.installError {
                VStack(alignment: .leading, spacing: 10) {
                    NoticePanel(symbol: "exclamationmark.triangle.fill",
                                title: L("æ æ³å¼å§å®è£"),
                                message: error,
                                tint: Theme.danger)
                    SecondaryActionButton(title: L("å³é­"), systemImage: "xmark") {
                        model.dismissOutcome()
                    }
                }
            }
            actionsSection
        }
    }

    private var actionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: L("å®è£åºç¨"))
            localDevVPNCard
            ipaCard
        }
    }

    private var localDevVPNCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    IconTile(symbol: "network", side: 34)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("å®è£ LocalDevVPN"))
                            .font(.cardTitle)
                        Text(LD("å®è£åç½®ç LocalDevVPNï¼æå½åæææå¡éæ© c1f2 / a775 åï¼ï¼èªå¨å®æææåæ­¥ãSINF å¤çãä¸ä¼ ä¸å®è£ã"))
                            .font(.cardBody)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                PrimaryActionButton(title: L("å®è£ LocalDevVPN"), systemImage: "arrow.down.app") {
                    model.run(source: .localDevVPN)
                }
                .disabled(!model.hasPairing)
            }
        }
    }

    private var ipaCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    IconTile(symbol: "shippingbox", side: 34)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("å®è£ IPA æä»¶"))
                            .font(.cardTitle)
                        Text(LD("éæ© App Store å·²ä¸æ¶çå å¯ IPAï¼æ¯æ c1f2 / a775ï¼å¶ä»è´¦æ·åéæä¾æºå­è¯ï¼ï¼æªå å¯æå·²è§£å¯ç IPA ä¸æä¾å®è£ãå¯å¤éï¼æ¯æä»å¶å® App åäº«å¯¼å¥ã"))
                            .font(.cardBody)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if model.importedIPAs.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("è¿æ²¡æå¯¼å¥ IPA"))
                            .font(.rowTitleMedium)
                        Text(L("ç¹å»ä¸æ¹æé®éæ©ï¼æä»å¶å® App åäº«å° 3uFPSync-iOSã"))
                            .font(.rowCaption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.field, in: RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous))
                } else {
                    HStack {
                        Text(L("å·²å¯¼å¥ç IPA"))
                            .font(.rowCaption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(String(format: L("å·²é %d ä¸ª"), model.selectedIPAs.count))
                            .font(.rowCaption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    VStack(spacing: 8) {
                        ForEach(model.importedIPAs) { ipa in
                            importedIPARow(ipa)
                        }
                    }
                }
                SecondaryActionButton(title: L("éæ© IPA æä»¶"), systemImage: "doc.badge.plus") {
                    showIPAImporter = true
                }
                if !model.importedIPAs.isEmpty {
                    PrimaryActionButton(title: L("å®è£ IPA"), systemImage: "arrow.down.app") {
                        model.installSelectedIPAs()
                    }
                    .disabled(!model.hasPairing || model.selectedIPAs.isEmpty)
                }
            }
        }
    }

    private func importedIPARow(_ ipa: SelectedIPA) -> some View {
        let selected = model.selectedIPAIDs.contains(ipa.id)
        return HStack(spacing: 6) {
            Button {
                model.toggleSelection(for: ipa)
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? Theme.accent : Color.secondary)
                        .accessibilityHidden(true)
                    IconTile(symbol: "doc.zipper", tint: selected ? Theme.accent : Color.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ipa.originalName)
                            .font(.rowTitleMedium)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(byteCountText(ipa.byteCount))
                            .font(.rowCaption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(selected
                ? String(format: L("%@ï¼å·²éä¸­"), ipa.originalName)
                : String(format: L("%@ï¼æªéä¸­"), ipa.originalName))
            Button {
                model.removeImportedIPA(ipa)
            } label: {
                Image(systemName: "xmark.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(format: L("ç§»é¤ %@"), ipa.originalName))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Theme.field, in: RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous)
                .strokeBorder(selected ? Theme.accent.opacity(0.45) : Color.clear, lineWidth: 1)
        )
    }

    // MARK: Install activity

    private var activityCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 12) {
                    if installFailed {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title2)
                            .foregroundStyle(Theme.danger)
                            .accessibilityHidden(true)
                    } else {
                        ProgressView()
                            .controlSize(.regular)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(activityTitle)
                            .font(.cardTitle)
                        Text(activitySubtitle)
                            .font(.cardBody)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }

                if !installFailed {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: min(max(model.progress, 0), 1))
                            .progressViewStyle(.linear)
                            .tint(Theme.accent)
                            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: model.progress)
                            .accessibilityLabel(L("å®è£è¿åº¦"))
                            .accessibilityValue("\(model.progressPercent)%")
                        HStack(alignment: .firstTextBaseline) {
                            Text(model.stageMessage.isEmpty ? L("æ­£å¨åå¤â¦") : model.stageMessage)
                                .font(.rowCaption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Text("\(model.progressPercent)%")
                                .font(.technicalSmall)
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 0) {
                    let stages = model.displayedStages
                    ForEach(Array(stages.enumerated()), id: \.offset) { index, stage in
                        stageRow(stage, isLast: index == stages.count - 1)
                    }
                }

                if installFailed {
                    if let error = model.installError {
                        NoticePanel(symbol: "exclamationmark.triangle.fill",
                                    title: model.activeSource == .reauthorize ? L("æææªå®æ") : L("å®è£æªå®æ"),
                                    message: error,
                                    tint: Theme.danger)
                    }
                    VStack(spacing: 10) {
                        if model.activeSource != nil {
                            PrimaryActionButton(title: L("éè¯"), systemImage: "arrow.clockwise") {
                                model.retryLastInstall()
                            }
                        }
                        SecondaryActionButton(title: L("å³é­"), systemImage: "xmark") {
                            model.dismissOutcome()
                        }
                    }
                } else {
                    SecondaryActionButton(title: model.isCancelling ? L("æ­£å¨åæ¶â¦") : L("åæ¶å®è£"),
                                          systemImage: "stop.circle",
                                          tint: Theme.danger) {
                        model.cancelInstall()
                    }
                    .disabled(model.isCancelling)
                }
            }
        }
    }

    private var activityTitle: String {
        let reauthorizing = model.activeSource == .reauthorize
        if installFailed { return reauthorizing ? L("æææªå®æ") : L("å®è£æªå®æ") }
        if model.isCancelling { return L("æ­£å¨åæ¶â¦") }
        if reauthorizing { return L("æ­£å¨éæ°ææ") }
        let name = model.activeSource?.displayName ?? L("åºç¨")
        if model.batchTotal > 1 {
            return String(format: L("æ­£å¨å®è£ %@ (ç¬¬ %d / %d ä¸ª)"),
                          name, model.batchIndex + 1, model.batchTotal)
        }
        return String(format: L("æ­£å¨å®è£ %@"), name)
    }

    private var activitySubtitle: String {
        if installFailed { return L("å¯ä»¥éè¯ï¼æå³é­åéæ°éæ©å®è£æºã") }
        if model.isCancelling { return L("æ­£å¨ç­å¾å½åæ­¥éª¤å®å¨ç»æã") }
        return L("è¯·ä¿æè®¾å¤è¿æ¥ï¼å¹¶è®© App ä¿æå¨åå°ã")
    }

    private enum StageVisualState {
        case pending, active, done, failed
    }

    private func stageState(for stage: InstallStage) -> StageVisualState {
        guard let active = model.activeStage else { return .pending }
        if installFailed {
            if stage.rawValue < active.rawValue { return .done }
            if stage.rawValue == active.rawValue { return .failed }
            return .pending
        }
        if stage.rawValue < active.rawValue { return .done }
        if stage.rawValue == active.rawValue { return .active }
        return .pending
    }

    private func stageDetail(for stage: InstallStage, state: StageVisualState) -> String {
        switch state {
        case .pending: return L("ç­å¾ä¸­")
        case .active: return model.stageMessage.isEmpty ? L("è¿è¡ä¸­") : model.stageMessage
        case .done: return model.stageNotes[stage.rawValue] ?? L("å·²å®æ")
        case .failed: return L("æªå®æ")
        }
    }

    private func stageRow(_ stage: InstallStage, isLast: Bool) -> some View {
        let state = stageState(for: stage)
        let detail = stageDetail(for: stage, state: state)
        return HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                stageNode(stage, state: state)
                    .frame(width: 28, height: 28)
                if !isLast {
                    Rectangle()
                        .fill(state == .done ? Theme.accent.opacity(0.55)
                                             : Color(uiColor: .separator).opacity(0.7))
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                        .padding(.vertical, 2)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(stage.title)
                    .font(state == .pending ? .rowTitle : .rowTitleMedium)
                    .foregroundStyle(state == .pending ? Color.secondary : Color.primary)
                Text(detail)
                    .font(.rowCaption)
                    .foregroundStyle(state == .failed ? Theme.danger : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, isLast ? 0 : 14)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stage.title)ï¼\(detail)")
    }

    @ViewBuilder
    private func stageNode(_ stage: InstallStage, state: StageVisualState) -> some View {
        ZStack {
            Circle()
                .fill(nodeTint(state).opacity(state == .pending ? 0.06 : 0.14))
            Circle()
                .strokeBorder(nodeTint(state).opacity(state == .pending ? 0.25 : 0.50), lineWidth: 1)
            switch state {
            case .pending:
                Image(systemName: stage.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            case .active:
                ProgressView()
                    .controlSize(.mini)
            case .done:
                Image(systemName: "checkmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.accent)
            case .failed:
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.danger)
            }
        }
        .accessibilityHidden(true)
    }

    private func nodeTint(_ state: StageVisualState) -> Color {
        switch state {
        case .pending: return .secondary
        case .active, .done: return Theme.accent
        case .failed: return Theme.danger
        }
    }

    // MARK: Success

    private var batchSummaryCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: model.batchReports.allSatisfy(\.installed)
                          ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.title)
                        .foregroundStyle(model.batchReports.allSatisfy(\.installed) ? Theme.success : Theme.warning)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("æ¹éå®è£"))
                            .font(.cardTitle)
                        Text(model.batchReports.allSatisfy(\.installed)
                             ? L("å¨é¨æå")
                             : String(format: L("%d ä¸ªæå Â· %d ä¸ªå¤±è´¥"),
                                      model.batchSucceededCount,
                                      model.batchReports.count - model.batchSucceededCount))
                            .font(.cardBody)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(model.batchReports.enumerated()), id: \.offset) { _, report in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: report.installed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(report.installed ? Theme.accent : Theme.danger)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(report.appName)
                                    .font(.rowTitleMedium)
                                if !report.message.isEmpty {
                                    Text(report.message)
                                        .font(.rowCaption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous))
                PrimaryActionButton(title: L("åæ¥ä¸æ¬¡"), systemImage: "arrow.clockwise") {
                    model.retryLastInstall()
                }
                SecondaryActionButton(title: L("å®æ"), systemImage: "checkmark") {
                    model.dismissOutcome()
                }
            }
        }
    }

    private func successCard(_ report: InstallReport) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title)
                        .foregroundStyle(Theme.success)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.activeSource == .reauthorize ? L("ææå®æ") : L("å®è£å®æ"))
                            .font(.cardTitle)
                        Text(report.appName)
                            .font(.rowTitleMedium)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 10) {
                    DetailRow(label: model.activeSource == .reauthorize ? L("é¡¹ç®") : L("åºç¨"),
                              value: report.appName)
                    if let bundleID = report.bundleIdentifier, !bundleID.isEmpty {
                        DetailRow(label: "Bundle ID", value: bundleID, monospaced: true)
                    }
                    if !report.message.isEmpty {
                        DetailRow(label: L("ç»æ"), value: report.message)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: Theme.fieldRadius, style: .continuous))
                PrimaryActionButton(title: L("åæ¥ä¸æ¬¡"), systemImage: "arrow.clockwise") {
                    model.retryLastInstall()
                }
                SecondaryActionButton(title: L("å®æ"), systemImage: "checkmark") {
                    model.dismissOutcome()
                }
            }
        }
    }

    private var footerNote: some View {
        Text(L("å®è£éè¦å·²å®æçéå¯¹è®°å½ï¼ä»¥åå¯ç¨çåç½®åç¯æå¤é¨åç¯è¿æ¥ã"))
            .font(.rowCaption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 4)
            .padding(.horizontal, 8)
    }

    private var selectionErrorBinding: Binding<Bool> {
        Binding(get: { model.selectionError != nil },
                set: { if !$0 { model.selectionError = nil } })
    }
}
