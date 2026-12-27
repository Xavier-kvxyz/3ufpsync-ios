import Darwin
import Foundation
import IDevice

// Full install flow: pairing tunnel â device info â 3u step2 â ATC
// RequestingSync/ReadyForSync â AFC afsync.rq/.sig â 3u step3 â AFC write
// afsync.rs/.sig â FinishedSyncingMetadata â IPA repersonalize (for imported
// IPAs) â upload to /PublicStaging â InstallationProxy install.

private struct InstallFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private struct DeviceInfo {
    var udid: String?
    var productVersion: String?
    var productType: String?
    var buildVersion: String?
    var fairPlayCertificate: Data?
    var fairPlayDeviceType: UInt64?
    var keyTypeSupportVersion: UInt64?
}

extension InstallEngine {
    static func flowRun(configuration: Configuration, source: InstallSource,
                        cancelToken: CancelToken,
                        onEvent: @escaping (InstallEvent) -> Void) {
        var stage: InstallStage = .prepare
        var bundleID: String?
        var appName = source.displayName

        func log(_ line: String) { onEvent(.log(line)) }
        func stageEvent(_ next: InstallStage, _ message: String) {
            stage = next
            onEvent(.stage(next, message))
        }
        func checkCancelled() throws {
            if cancelToken.isCancelled {
                throw InstallFailure(message: L("å·²åæ¶"))
            }
        }
        func finishFailure(_ error: Error) {
            let message = error.localizedDescription
            log(String(format: L("å®è£å¤±è´¥ï¼%@"), String(message)))
            onEvent(.finished(InstallReport(appName: appName, bundleIdentifier: bundleID,
                                            installed: false, message: message)))
        }

        do {
            idevice_set_global_timeout(60)
            guard isValidIPv4(configuration.peerIP) else {
                throw InstallFailure(message: String(format: L("å¯¹ç«¯å°åä¸æ¯ IPv4ï¼%@"), String(configuration.peerIP)))
            }
            guard configuration.pairingKind.hasRPPairing || configuration.pairingKind.hasLockdown else {
                throw InstallFailure(message: "éå¯¹æä»¶ä¸æ¯æå®è£")
            }
            log(String(format: LD("éå¯¹æä»¶ï¼ç±»å=%@ hasLockdown=%@ hasRPPairing=%@ bytes=%d"), String(configuration.pairingKind.displayName), String(describing: configuration.pairingKind.hasLockdown), String(describing: configuration.pairingKind.hasRPPairing), Int(configuration.pairingData.count)))

            var adapter: OpaquePointer? = nil
            var handshake: OpaquePointer? = nil
            var directHeartbeat: DirectHeartbeat? = nil
            var tunnelDescription = ""

            // Classic/composite pairing file: try the VPN-free direct lockdown
            // route first. It uses Wi-Fi or the Personal Hotspot bridge and
            // needs no LocalDevVPN. RPPairing files skip this branch.
            if configuration.pairingKind.hasLockdown {
                stageEvent(.prepare, L("æ­£å¨å»ºç«éå¯¹é§éâ¦"))
                log(LD("éå¯¹æ¹å¼=ç´è¿ï¼å VPNï¼"))
                do {
                    let direct = try DirectTunnel.open(pairingData: configuration.pairingData, log: log)
                    adapter = direct.adapter
                    handshake = direct.handshake
                    directHeartbeat = direct.heartbeat
                    tunnelDescription = "ç´è¿ï¼å VPNï¼"
                    log(LD("ç´è¿éå¯¹é§éä¸ RSD æ¡æå·²å»ºç«"))
                } catch {
                    log(String(format: LD("ç´è¿éå¯¹å¤±è´¥ï¼%@"), error.localizedDescription))
                    if !configuration.pairingKind.hasRPPairing {
                        log(LD("ç´è¿å¤±è´¥ä¸éå¯¹æä»¶æ  RPPairingï¼ä¸åé"))
                        throw InstallFailure(message: error.localizedDescription)
                    }
                    log(LD("ç´è¿å¤±è´¥ï¼åéå°è¿ç¨éå¯¹ / åç½®åç¯"))
                }
            }

            if adapter == nil || handshake == nil {
                var pairingFile: OpaquePointer? = nil
                let parseErr = configuration.pairingData.withUnsafeBytes { buf in
                    rp_pairing_file_from_bytes(buf.baseAddress?.assumingMemoryBound(to: UInt8.self),
                                               UInt(configuration.pairingData.count), &pairingFile)
                }
                if let parseErr { throw ffiFailure(parseErr) }
                guard let pairingFile else { throw InstallFailure(message: L("éå¯¹æä»¶å¥æä¸ºç©º")) }
                defer { rp_pairing_file_free(pairingFile) }

                stageEvent(.prepare, L("æ­£å¨å»ºç«éå¯¹é§éâ¦"))
                log(String(format: L("éå¯¹æ¹å¼=è¿ç¨éå¯¹ peer=%@ remotePairingPort=%d"), String(configuration.peerIP), Int(configuration.remotePairingPort)))

                let portResolution = RemotePairingPortResolver.resolve(
                    preferred: configuration.remotePairingPort,
                    host: configuration.peerIP,
                    timeout: 3)
                let effectivePort = portResolution.port
                log(String(format: L("éå¯¹ç«¯å£è§£æï¼éç½®=%d å®é=%d æ¥æº=%@ Wi-Fi=%@ å¯è¾¾=%@"), Int(configuration.remotePairingPort), Int(effectivePort), String(portResolution.source), String(portResolution.hasWiFi ? L("å·²è¿æ¥") : L("æªè¿æ¥")), String(portResolution.reachable ? L("æ¯") : L("å¦"))))

                var lastTunnelFailure: String?
                for attempt in 1...3 {
                    try checkCancelled()
                    var newAdapter: OpaquePointer? = nil
                    var newHandshake: OpaquePointer? = nil
                    var tunnelErr: UnsafeMutablePointer<IdeviceFfiError>? = nil
                    withSockaddr(ip: configuration.peerIP, port: effectivePort) { ptr, len in
                        tunnelErr = "3uFPSync".withCString { host in
                            tunnel_create_rppairing(ptr, len, host, pairingFile, nil, nil,
                                                    &newAdapter, &newHandshake)
                        }
                    }
                    if let tunnelErr {
                        lastTunnelFailure = AfcIO.describe(tunnelErr)
                        idevice_error_free(tunnelErr)
                        log(String(format: L("éå¯¹é§éè¿æ¥å¤±è´¥ï¼ç¬¬ %d/3 æ¬¡ï¼ï¼%@"), Int(attempt), String(lastTunnelFailure ?? "")))
                    } else if let newAdapter, let newHandshake {
                        adapter = newAdapter
                        handshake = newHandshake
                        break
                    } else {
                        lastTunnelFailure = L("éå¯¹é§éå¥æä¸ºç©º")
                        log(String(format: L("éå¯¹é§éè¿æ¥å¤±è´¥ï¼ç¬¬ %d/3 æ¬¡ï¼ï¼å¥æä¸ºç©º"), Int(attempt)))
                    }
                    if attempt < 3 { usleep(800_000) }
                }
                guard let adapter, let handshake else {
                    let raw = lastTunnelFailure ?? L("æªç¥éè¯¯")
                    if !portResolution.hasWiFi {
                        throw InstallFailure(message: String(format: L("æ æ³è¿æ¥éå¯¹ç«¯å£ %@:%dï¼%@ï¼ãå½åæªè¿æ¥ Wi-Fiï¼iOS å¨ä»ä½¿ç¨èçªæ°æ®æ¶ä¼å³é­è¿ç¨éå¯¹ç«¯å£ï¼è¯·è¿æ¥ Wi-Fi åéè¯"), String(configuration.peerIP), Int(effectivePort), String(raw)))
                    }
                    if !portResolution.reachable {
                        throw InstallFailure(message: String(format: L("æ æ³è¿æ¥éå¯¹ç«¯å£ %@:%dï¼%@ï¼ãç«¯å£ä¸å¯è¾¾ï¼è¯·ç¡®è®¤åç½®åç¯æ LocalDevVPN ç­å¤é¨åç¯å·²çæ­£è¿éï¼å¹¶ä¿æ Wi-Fi è¿æ¥"), String(configuration.peerIP), Int(effectivePort), String(raw)))
                    }
                    throw InstallFailure(message: String(format: L("éå¯¹é§éè¿æ¥å¤±è´¥ï¼ç«¯å£ %dï¼å·²éè¯ 3 æ¬¡ï¼ï¼%@"), Int(effectivePort), String(raw)))
                }
                UserDefaults.standard.set(Int(effectivePort), forKey: "effectiveRemotePairingPort")
                tunnelDescription = "è¿ç¨éå¯¹ï¼åç¯ï¼"
                log(String(format: L("éå¯¹é§éä¸ RSD æ¡æå·²å»ºç«ï¼ç«¯å£ %dï¼"), Int(effectivePort)))
            }

            guard let adapter, let handshake else {
                throw InstallFailure(message: L("éå¯¹é§éå¥æä¸ºç©º"))
            }
            defer {
                directHeartbeat?.stop()
                rsd_handshake_free(handshake)
                adapter_free(adapter)
            }
            try checkCancelled()
            log(String(format: LD("éå¯¹é§éä¸ RSD æ¡æå·²å»ºç«ï¼%@"), tunnelDescription))
            onEvent(.progress(0.5))

            // Device info via RSD lockdown.
            stageEvent(.prepare, L("æ­£å¨è¯»åè®¾å¤ä¿¡æ¯â¦"))
            let info = try readDeviceInfo(adapter: adapter, handshake: handshake, log: log)
            guard let udid = info.udid, !udid.isEmpty else {
                throw InstallFailure(message: L("æ²¡æè¯»å°è®¾å¤ UDID"))
            }
            let fpCert = info.fairPlayCertificate ?? Data()
            let fpDeviceType = UInt32(info.fairPlayDeviceType ?? 0)
            let keyTypeSupport = UInt32(info.keyTypeSupportVersion ?? 0)
            log(String(format: L("è®¾å¤ï¼%@ iOS %@ UDID %@ FairPlay è¯ä¹¦ %d å­è è®¾å¤ç±»å %d KeyType %d"), String(info.productType ?? "?"), String(info.productVersion ?? "?"), String(ThreeUPack.maskedUDID(udid)), Int(fpCert.count), Int(fpDeviceType), Int(keyTypeSupport)))
            onEvent(.progress(1.0))
            try checkCancelled()

            // AFC connection is kept for auth files and IPA staging.
            var afc: OpaquePointer? = nil
            if let err = afc_client_connect_rsd(adapter, handshake, &afc) {
                throw ffiFailure(err)
            }
            guard let afc else { throw InstallFailure(message: L("AFC å¥æä¸ºç©º")) }
            defer { afc_client_free(afc) }

            // MARK: - Authorize
            let skipAuth = source != .reauthorize && configuration.skipAuthorization
            if skipAuth {
                stageEvent(.authorize, L("ä½¿ç¨å·²ä¿å­çè®¾å¤ææ"))
                log(String(format: LD("å·²ææï¼è·³è¿ step2 / ATC / step3 å¨çº¿è®¤è¯ï¼æææå¡=%@ï¼"), configuration.authProvider.displayName))
                onEvent(.progress(1.0))
                try checkCancelled()
            } else {
                try performAuthorization(adapter: adapter, handshake: handshake, afc: afc,
                                         udid: udid, fpCert: fpCert, fpDeviceType: fpDeviceType,
                                         keyTypeSupport: keyTypeSupport,
                                         authProvider: configuration.authProvider,
                                         cancelToken: cancelToken,
                                         announceProgress: true, stageEvent: stageEvent,
                                         log: log, onEvent: onEvent)
                try checkCancelled()
            }

            // MARK: - Reauthorize / Repackage
            if case .reauthorize = source {
                stageEvent(.finished, L("ææå·²éæ°åå¥"))
                log(L("éæ°ææå®æï¼æªå®è£ä»»ä½åºç¨ï¼"))
                onEvent(.finished(InstallReport(appName: L("è®¾å¤ææ"), bundleIdentifier: nil,
                                                installed: true, message: L("è®¾å¤ææå·²éæ°åå¥"))))
                return
            }

            stageEvent(.repackage, L("æ­£å¨åå¤ IPAâ¦"))
            let workDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("3uFPSync-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: workDir) }

            let ipaToInstall: URL
            switch source {
            case .localDevVPN:
                guard let bundled = Bundle.main.url(forResource: configuration.authProvider.bundledLocalDevVPNResource,
                                                    withExtension: "ipa") else {
                    throw InstallFailure(message: L("åç½® LocalDevVPN IPA ç¼ºå¤±"))
                }
                ipaToInstall = bundled
                appName = "LocalDevVPN"
                bundleID = "com.jkcoxson.LocalDevVPN"
                let size = (try? bundled.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                log(String(format: LD("ä½¿ç¨åç½® LocalDevVPN IPAï¼%d å­èï¼å·²éå¯¹ %@ ææéæ°ä¸ªæ§åï¼"), Int(size), configuration.authProvider.displayName))
                onEvent(.progress(1.0))
            case .reauthorize:
                throw InstallFailure(message: L("éæ°æææµç¨ä¸åºè¿å¥ IPA å¤çé¶æ®µ"))
            case .ipaFile(let url):
                stageEvent(.repackage, L("æ­£å¨è¯»å IPA æä»¶â¦"))
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let inputCopy = workDir.appendingPathComponent("input.ipa")
                try FileManager.default.copyItem(at: url, to: inputCopy)
                let output = workDir.appendingPathComponent("personalized.ipa")
                stageEvent(.repackage, L("æ­£å¨æ£æ¥å¹¶éæ°ä¸ªæ§å SINFâ¦"))
                let result = try IPAPersonalizer.personalize(ipaURL: inputCopy,
                                                             outputURL: output,
                                                             target: configuration.authProvider.personalizeTarget,
                                                             sourceCredentialHex: configuration.sourceCredentialHex,
                                                             stripMetadata: true,
                                                             log: log)
                ipaToInstall = output
                appName = result.displayName ?? source.displayName
                bundleID = result.bundleIdentifier
                log(String(format: L("IPA å¤çå®æï¼SINF ä¿®æ¹ %d ä¸ªï¼è·³è¿ %d ä¸ªï¼å± %d ä¸ªï¼"), Int(result.modifiedSINFs), Int(result.skippedSINFs), Int(result.totalSINFs)))
                onEvent(.progress(1.0))
            }
            try checkCancelled()

            // MARK: - Upload
            stageEvent(.upload, L("æ­£å¨ä¸ä¼ å®è£åâ¦"))
            AfcIO.makeDirectory(client: afc, path: "/PublicStaging")
            // åºå®æä»¶åï¼åå æä¸æ¬¡å¼å¸¸éåºå¯è½çä¸çåååï¼åä¸ä¼ ã
            let remotePath = "/PublicStaging/fpsync-staging.ipa"
            AfcIO.remove(client: afc, path: remotePath)
            defer { AfcIO.remove(client: afc, path: remotePath) }

            let writeHandle = try AfcIO.openWrite(client: afc, path: remotePath)
            var closed = false
            defer { if !closed { AfcIO.close(handle: writeHandle) } }
            let fileHandle = try FileHandle(forReadingFrom: ipaToInstall)
            defer { try? fileHandle.close() }
            let total = (try? ipaToInstall.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            var sent = 0
            var lastLoggedMB = -1
            log(String(format: LD("å¼å§ä¸ä¼ ï¼%d å­è â %@"), Int(total), String(remotePath)))
            while true {
                try checkCancelled()
                let chunk = try fileHandle.read(upToCount: 64 * 1024) ?? Data()
                if chunk.isEmpty { break }
                try AfcIO.write(handle: writeHandle, data: chunk, checkCancelled: checkCancelled)
                sent += chunk.count
                if total > 0 {
                    onEvent(.progress(min(1, Double(sent) / Double(total))))
                }
                let mb = sent / (1024 * 1024)
                if mb != lastLoggedMB {
                    lastLoggedMB = mb
                    log(String(format: L("å·²ä¸ä¼  %d MB / %d MB"), Int(mb), Int(max(1, total / (1024 * 1024)))))
                }
            }
            AfcIO.close(handle: writeHandle)
            closed = true
            log(String(format: L("ä¸ä¼ å®æï¼%d å­è â %@"), Int(sent), String(remotePath)))
            onEvent(.progress(1.0))
            try checkCancelled()

            // MARK: - Install
            stageEvent(.install, L("æ­£å¨å®è£â¦"))
            let ipaSizeBytes = (try? ipaToInstall.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            let ipaSizeMB = Double(max(1, ipaSizeBytes)) / (1024 * 1024)
            let installTimeout = min(900, max(180, 180 + ipaSizeMB * 0.5))
            log(String(format: L("å®è£é¶æ®µè¶æ¶ %d ç§ï¼IPA %d MBï¼"), Int(installTimeout), Int(ipaSizeMB)))
            func runInstall() throws -> Bool {
                try installPackageRaw(adapter: adapter, handshake: handshake,
                                      remotePath: remotePath, bundleIdentifier: bundleID,
                                      timeout: installTimeout, cancelToken: cancelToken, log: log,
                                      onProgress: { onEvent(.progress($0)) })
            }
            var skipped = false
            do {
                skipped = try runInstall()
            } catch let failure as InstallFailure where skipAuth && isKeybagMismatch(failure.message) {
                log(L("å®è£æç¤º keybag ææä¸å¹éï¼åéå®æ´ææåæ­¥åéè¯"))
                stageEvent(.install, L("ææå¤±æï¼æ­£å¨éæ°ææå¹¶éè¯â¦"))
                try performAuthorization(adapter: adapter, handshake: handshake, afc: afc,
                                         udid: udid, fpCert: fpCert, fpDeviceType: fpDeviceType,
                                         keyTypeSupport: keyTypeSupport,
                                         authProvider: configuration.authProvider,
                                         cancelToken: cancelToken,
                                         announceProgress: false, stageEvent: stageEvent,
                                         log: log, onEvent: onEvent)
                try checkCancelled()
                stageEvent(.install, L("æ­£å¨å®è£â¦"))
                skipped = try runInstall()
            }
            if skipped {
                log(String(format: L("è®¾å¤ä¸å·²å®è£ %@ï¼è·³è¿éå¤å®è£"), String(appName)))
            } else {
                log(L("installd å®è£å®æ"))
            }
            if skipAuth && !skipped {
                onEvent(.authorized(udid: udid))
            }

            stageEvent(.finished, skipped ? L("å·²å®è£") : L("å®è£å®æ"))
            onEvent(.finished(InstallReport(appName: appName, bundleIdentifier: bundleID,
                                            installed: true,
                                            message: skipped
                                                ? String(format: L("%@ å·²å®è£ï¼å·²è·³è¿éå¤å®è£"), appName)
                                                : String(format: L("%@ å·²å®è£"), appName))))
        } catch {
            if !(error is InstallFailure) || (error as? InstallFailure)?.message != L("å·²åæ¶") {
                log(String(format: L("é¶æ®µ %d åºéï¼%@"), Int(stage.rawValue), String(error.localizedDescription)))
            }
            finishFailure(error)
        }
    }

    // MARK: - Authorization

    /// Runs the 3u AirFair sync (step2 â ATC â step3 â FinishedSyncingMetadata)
    /// and writes the device keybag authorization. `announceProgress` is false
    /// when retrying from inside the install stage after a stale-keybag error.
    private static func performAuthorization(adapter: OpaquePointer, handshake: OpaquePointer,
                                             afc: OpaquePointer, udid: String,
                                             fpCert: Data, fpDeviceType: UInt32,
                                             keyTypeSupport: UInt32,
                                             authProvider: InstallEngine.AuthProvider,
                                             cancelToken: CancelToken,
                                             announceProgress: Bool,
                                             stageEvent: (InstallStage, String) -> Void,
                                             log: @escaping (String) -> Void,
                                             onEvent: @escaping (InstallEvent) -> Void) throws {
        func checkCancelled() throws {
            if cancelToken.isCancelled { throw InstallFailure(message: L("å·²åæ¶")) }
        }
        func progress(_ value: Double) {
            if announceProgress { onEvent(.progress(value)) }
        }
        if announceProgress { stageEvent(.authorize, String(format: LD("æ­£å¨å %@ éªè¯è®¾å¤â¦"), authProvider.displayName)) }
        let threeU = ThreeUClient(server: authProvider == .i4 ? .i4 : .threeU)
        let step2 = try threeU.step2(udid: udid, log: log)
        log(String(format: L("step2 éè¿ï¼value=0x%08x Grappa %d å­è"), step2.value, step2.grappa.count))
        progress(0.25)
        try checkCancelled()

        guard let atcPort = rsdServicePort(handshake: handshake,
                                           name: "com.apple.atc.shim.remote", log: log) else {
            throw InstallFailure(message: L("RSD æ²¡æå¬å¸ com.apple.atc.shim.remote"))
        }
        var atcStreamRaw: OpaquePointer? = nil
        if let err = adapter_connect(adapter, atcPort, &atcStreamRaw) {
            throw ffiFailure(err)
        }
        guard let atcStream = atcStreamRaw else { throw InstallFailure(message: L("ATC æµå¥æä¸ºç©º")) }
        defer { if let atcStreamRaw { idevice_stream_free(atcStreamRaw) } }

        let atcConnection = AtcConnection(adapterStream: atcStream, log: log)
        let atcResult = AtcHandshake.run(connection: atcConnection, grappa: step2.grappa,
                                         timeout: 30, cancelToken: cancelToken,
                                         rsdCheckinLabel: "3uFPSync", log: log)
        let outcome: AtcHandshake.Outcome
        switch atcResult {
        case .success(let value): outcome = value
        case .failure(let failure): throw InstallFailure(message: failure.message)
        }
        guard let readyGrappa = outcome.readyGrappa, !readyGrappa.isEmpty else {
            throw InstallFailure(message: L("ReadyForSync éæ²¡æ DeviceInfo.Grappa"))
        }
        log(String(format: L("ReadyForSync å®æï¼DeviceInfo.Grappa=%d å­è"), Int(readyGrappa.count)))
        progress(0.5)
        try checkCancelled()

        let rq = try AfcIO.readFile(client: afc, path: "/AirFair/sync/afsync.rq")
        let rqSig = try AfcIO.readFile(client: afc, path: "/AirFair/sync/afsync.rq.sig")
        log(String(format: L("è¯»å afsync.rq=%d å­èï¼afsync.rq.sig=%d å­è"), Int(rq.count), Int(rqSig.count)))
        progress(0.65)

        if announceProgress { stageEvent(.authorize, L("æ­£å¨æäº¤ step3 ææâ¦")) }
        let step3 = try threeU.step3(deviceType: fpDeviceType, keyTypeSupport: keyTypeSupport,
                                     step2Value: step2.value, udid: udid,
                                     certificate: fpCert, readyGrappa: readyGrappa,
                                     rq: rq, rqSig: rqSig, log: log)
        if !step3.crcMatches { log(L("è­¦åï¼step3 ååº CRC ä¸å¹éï¼ç»§ç»­ï¼")) }
        log(String(format: L("step3 éè¿ï¼afsync.rs=%d å­èï¼afsync.rs.sig=%d å­è"), Int(step3.rs.count), Int(step3.rsSig.count)))
        progress(0.8)

        try AfcIO.writeFile(client: afc, path: "/AirFair/sync/afsync.rs", data: step3.rs)
        try AfcIO.writeFile(client: afc, path: "/AirFair/sync/afsync.rs.sig", data: step3.rsSig)
        log(L("å·²åå¥ /AirFair/sync/afsync.rs ä¸ .sig"))

        switch AtcHandshake.finishSync(connection: atcConnection, cancelToken: cancelToken, log: log) {
        case .success:
            log(L("FinishedSyncingMetadata å·²åé"))
        case .failure(let failure):
            throw InstallFailure(message: failure.message)
        }
        log(L("ææåæ­¥å®æ") + (step3.numbers.isEmpty ? ""
            : "ï¼auth numbers: \(String(decoding: step3.numbers, as: UTF8.self))ï¼"))
        progress(1.0)
        onEvent(.authorized(udid: udid))
        idevice_stream_free(atcStream)
        atcStreamRaw = nil
    }

    private static func isKeybagMismatch(_ message: String) -> Bool {
        let lower = message.lowercased()
        return lower.contains("keybag") || lower.contains("matching key")
            || lower.contains("fairplay") || lower.contains("e8008018")
    }

    // MARK: - Raw InstallationProxy

    /// Own InstallationProxy client over the RSD shim so progress, errors and
    /// timeouts are visible (the FFI's blocking install hides all of them).
    /// Returns true when the app was already installed and installation was skipped.
    private static func installPackageRaw(adapter: OpaquePointer, handshake: OpaquePointer,
                                          remotePath: String, bundleIdentifier: String?,
                                          timeout: TimeInterval,
                                          cancelToken: CancelToken,
                                          log: @escaping (String) -> Void,
                                          onProgress: @escaping (Double) -> Void) throws -> Bool {
        let candidateNames = ["com.apple.mobile.installation_proxy.shim.remote",
                              "com.apple.mobile.installation_proxy"]
        var port: UInt16? = nil
        for name in candidateNames {
            if let found = silentRSDServicePort(handshake: handshake, name: name) {
                port = found
                log("RSD \(name) port=\(found)")
                break
            }
        }
        guard let port else { throw InstallFailure(message: L("RSD æ²¡æå¬å¸ installation_proxy æå¡")) }

        var streamRaw: OpaquePointer? = nil
        if let err = adapter_connect(adapter, port, &streamRaw) {
            throw ffiFailure(err)
        }
        guard let stream = streamRaw else { throw InstallFailure(message: L("InstallationProxy æµå¥æä¸ºç©º")) }
        defer { idevice_stream_free(stream) }

        let connection = AtcConnection(adapterStream: stream, log: log)
        switch AtcHandshake.performRSDCheckin(connection: connection, label: "3uFPSync",
                                              cancelToken: cancelToken, timeout: 15, log: log) {
        case .failure(let failure):
            throw InstallFailure(message: failure.message)
        case .success:
            break
        }

        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        let watchdog = ConnectionWatchdog(connection: connection, cancelToken: cancelToken,
                                          deadline: deadline)
        defer { watchdog.stop() }

        func readReply(deadline: TimeInterval) throws -> [String: Any] {
            while true {
                if cancelToken.isCancelled { throw InstallFailure(message: L("å·²åæ¶")) }
                if ProcessInfo.processInfo.systemUptime >= deadline || connection.wasForceClosed {
                    throw InstallFailure(message: L("ç­å¾ installd åå¤è¶æ¶"))
                }
                switch connection.nextBigEndianFrame() {
                case .failure(let message):
                    if cancelToken.isCancelled { throw InstallFailure(message: L("å·²åæ¶")) }
                    if ProcessInfo.processInfo.systemUptime >= deadline || connection.wasForceClosed {
                        throw InstallFailure(message: L("ç­å¾ installd åå¤è¶æ¶"))
                    }
                    throw InstallFailure(message: String(format: L("è¯»å installd åå¤å¤±è´¥ï¼%@"), String(message)))
                case .frame(let reply):
                    return reply
                }
            }
        }

        // Lookup first: avoid Install failing on an already-present bundle.
        var alreadyInstalled = false
        if let bundleID = bundleIdentifier, !bundleID.isEmpty {
            let lookup: [String: Any] = [
                "Command": "Lookup",
                "ClientOptions": [
                    "ApplicationType": "Any",
                    "BundleIDs": [bundleID],
                ],
            ]
            if let error = connection.sendBigEndianPlist(lookup) {
                log(String(format: L("åé Lookup å¤±è´¥ï¼ç»§ç»­ææªå®è£å¤çï¼ï¼%@"), String(describing: error)))
            } else {
                do {
                    let reply = try readReply(deadline: deadline)
                    if let result = reply["LookupResult"] as? [String: Any],
                       let installed = result[bundleID] as? [String: Any] {
                        alreadyInstalled = true
                        let version = installed["CFBundleShortVersionString"] as? String ?? "?"
                        let path = installed["Path"] as? String ?? ""
                        log(String(format: L("è®¾å¤å·²å®è£ %@ çæ¬ %@ %@"), String(bundleID), String(version), String(path)))
                    } else {
                        log(String(format: L("è®¾å¤æªå®è£ %@"), String(bundleID)))
                    }
                } catch {
                    log(String(format: L("Lookup å¤±è´¥ï¼ç»§ç»­ææªå®è£å¤çï¼ï¼%@"), String(error.localizedDescription)))
                }
            }
        }

        if alreadyInstalled {
            // Built-in LocalDevVPN: keep the existing installation untouched.
            if bundleIdentifier == "com.jkcoxson.LocalDevVPN" {
                onProgress(1)
                return true
            }
            log(String(format: L("æ¹ç¨ Upgrade å½ä»¤è¦çå·²å®è£ç %@"), String(bundleIdentifier ?? L("åºç¨"))))
        }

        let command = alreadyInstalled ? "Upgrade" : "Install"
        let commandPlist: [String: Any] = [
            "Command": command,
            "ClientOptions": [String: Any](),
            "PackagePath": remotePath,
        ]
        if let error = connection.sendBigEndianPlist(commandPlist) {
            throw InstallFailure(message: String(format: L("åé %@ å½ä»¤å¤±è´¥ï¼%@"), String(command), String(describing: error)))
        }
        log(String(format: L("å·²åé %@ å½ä»¤ï¼ç­å¾ installd è¿åâ¦"), String(command)))

        while true {
            let reply: [String: Any]
            do {
                reply = try readReply(deadline: deadline)
            } catch {
                if ProcessInfo.processInfo.systemUptime >= deadline || connection.wasForceClosed {
                    throw InstallFailure(message: String(format: L("å®è£è¶æ¶ï¼%d ç§ï¼"), Int(timeout)))
                }
                throw error
            }
            log("installd â \(reply)")
            if let description = reply["ErrorDescription"] as? String {
                throw InstallFailure(message: String(format: L("å®è£å¤±è´¥ï¼%@"), String(description)))
            }
            if let error = reply["Error"], !(error is NSNull) {
                let text = (reply["ErrorString"] as? String) ?? "\(error)"
                throw InstallFailure(message: String(format: L("å®è£å¤±è´¥ï¼%@"), String(text)))
            }
            let status = reply["Status"] as? String
            if let percent = (reply["PercentComplete"] as? NSNumber)?.doubleValue {
                onProgress(min(1, max(0, percent / 100.0)))
            }
            if status == "Complete" {
                onProgress(1)
                return false
            }
        }
    }

    private static func silentRSDServicePort(handshake: OpaquePointer, name: String) -> UInt16? {
        var info: UnsafeMutablePointer<CRsdService>? = nil
        let err = name.withCString { rsd_get_service_info(handshake, $0, &info) }
        if let err {
            idevice_error_free(err)
            return nil
        }
        guard let info else { return nil }
        defer { rsd_free_service(info) }
        return info.pointee.port
    }

    // MARK: - Device info

    private static func readDeviceInfo(adapter: OpaquePointer, handshake: OpaquePointer,
                                       log: @escaping (String) -> Void) throws -> DeviceInfo {
        var client: OpaquePointer? = nil
        if let err = lockdownd_connect_rsd(adapter, handshake, &client) {
            throw ffiFailure(err)
        }
        guard let client else { throw InstallFailure(message: L("lockdown å¥æä¸ºç©º")) }
        defer { lockdownd_client_free(client) }

        var info = DeviceInfo()
        info.productVersion = lockdownString(client: client, key: "ProductVersion", domain: nil, log: log)
        info.udid = lockdownString(client: client, key: "UniqueDeviceID", domain: nil, log: log)
        info.productType = lockdownString(client: client, key: "ProductType", domain: nil, log: log)
        info.buildVersion = lockdownString(client: client, key: "BuildVersion", domain: nil, log: log)
        let domain = "com.apple.mobile.iTunes"
        info.fairPlayCertificate = lockdownData(client: client, key: "FairPlayCertificate",
                                                domain: domain, log: log)
        info.fairPlayDeviceType = lockdownUInt(client: client, key: "FairPlayDeviceType",
                                               domain: domain, log: log)
        info.keyTypeSupportVersion = lockdownUInt(client: client, key: "KeyTypeSupportVersion",
                                                  domain: domain, log: log)
        return info
    }

    private static func lockdownString(client: OpaquePointer, key: String, domain: String?,
                                       log: @escaping (String) -> Void) -> String? {
        var value: plist_t? = nil
        let err = fetchLockdownValue(client: client, key: key, domain: domain, value: &value)
        if let err { log(String(format: L("lockdownd_get_value %@ å¤±è´¥ï¼%@"), String(key), String(AfcIO.describe(err)))); idevice_error_free(err); return nil }
        guard let value else { return nil }
        defer { plist_free(value) }
        var stringPtr: UnsafeMutablePointer<CChar>? = nil
        plist_get_string_val(value, &stringPtr)
        guard let stringPtr else { return nil }
        let result = String(cString: stringPtr)
        plist_mem_free(stringPtr)
        return result
    }

    private static func lockdownData(client: OpaquePointer, key: String, domain: String?,
                                     log: @escaping (String) -> Void) -> Data? {
        var value: plist_t? = nil
        let err = fetchLockdownValue(client: client, key: key, domain: domain, value: &value)
        if let err { log(String(format: L("lockdownd_get_value %@ å¤±è´¥ï¼%@"), String(key), String(AfcIO.describe(err)))); idevice_error_free(err); return nil }
        guard let value else { return nil }
        defer { plist_free(value) }
        var dataPtr: UnsafeMutablePointer<CChar>? = nil
        var length: UInt64 = 0
        plist_get_data_val(value, &dataPtr, &length)
        guard let dataPtr else { return nil }
        let result = Data(bytes: dataPtr, count: Int(length))
        plist_mem_free(dataPtr)
        return result
    }

    private static func lockdownUInt(client: OpaquePointer, key: String, domain: String?,
                                     log: @escaping (String) -> Void) -> UInt64? {
        var value: plist_t? = nil
        let err = fetchLockdownValue(client: client, key: key, domain: domain, value: &value)
        if let err { log(String(format: L("lockdownd_get_value %@ å¤±è´¥ï¼%@"), String(key), String(AfcIO.describe(err)))); idevice_error_free(err); return nil }
        guard let value else { return nil }
        defer { plist_free(value) }
        var number: UInt64 = 0
        plist_get_uint_val(value, &number)
        return number
    }

    private static func fetchLockdownValue(client: OpaquePointer, key: String, domain: String?,
                                           value: inout plist_t?) -> UnsafeMutablePointer<IdeviceFfiError>? {
        key.withCString { keyPtr in
            if let domain {
                return domain.withCString { domainPtr in
                    lockdownd_get_value(client, keyPtr, domainPtr, &value)
                }
            }
            return lockdownd_get_value(client, keyPtr, nil, &value)
        }
    }

    // MARK: - FFI helpers

    static func isValidIPv4(_ ip: String) -> Bool {
        var addr = in_addr()
        return inet_pton(AF_INET, ip, &addr) == 1
    }

    private static func rsdServicePort(handshake: OpaquePointer, name: String,
                                       log: @escaping (String) -> Void) -> UInt16? {
        var info: UnsafeMutablePointer<CRsdService>? = nil
        let err = name.withCString { rsd_get_service_info(handshake, $0, &info) }
        if let err {
            log(String(format: L("rsd_get_service_info %@ å¤±è´¥ï¼%@"), String(name), String(AfcIO.describe(err))))
            idevice_error_free(err)
            return nil
        }
        guard let info else { return nil }
        defer { rsd_free_service(info) }
        log("RSD \(name) port=\(info.pointee.port) usesRemoteXPC=\(info.pointee.uses_remote_xpc)")
        return info.pointee.port
    }

    private static func ffiFailure(_ err: UnsafeMutablePointer<IdeviceFfiError>) -> InstallFailure {
        let detail = AfcIO.describe(err)
        idevice_error_free(err)
        return InstallFailure(message: detail)
    }

    private static func withSockaddr(ip: String, port: UInt16,
                                     _ body: (UnsafePointer<sockaddr>, socklen_t) -> Void) {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        inet_pton(AF_INET, ip, &addr.sin_addr)
        withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }
}
