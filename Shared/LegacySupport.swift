import Foundation

enum LegacySupport {
    static let classicKeys: Set<String> = [
        "HostID", "SystemBUID", "HostCertificate", "HostPrivateKey",
        "RootCertificate", "RootPrivateKey", "DeviceCertificate",
        "EscrowBag", "WiFiMACAddress", "UDID"
    ]

    static func isLegacyOS(major: Int) -> Bool {
        major == 15 || major == 16
    }

    static func classicPairingData(from data: Data) -> Data {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = plist as? [String: Any] else { return data }
        let filtered = dict.filter { classicKeys.contains($0.key) }
        guard filtered.count == classicKeys.count,
              let merged = try? PropertyListSerialization.data(fromPropertyList: filtered, format: .xml, options: 0) else { return data }
        return merged
    }
}
