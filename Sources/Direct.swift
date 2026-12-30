import Foundation
import CoreWLAN
import IOKit
import SystemConfiguration

struct DisplayAdvertisement {
    var groupOwner = false
    var available = false
    var name: String?

    init?(_ data: Data) {
        let bytes = Array(data)
        var i = 0
        var p2p = false, display = false
        while i < bytes.count {
            guard bytes.count - i >= 2 else { return nil }
            let end = i + 2 + Int(bytes[i+1])
            guard end <= bytes.count else { return nil }
            defer { i = end }
            guard bytes[i] == 221, end - i >= 6 else { continue }
            let oui = Array(bytes[i+2..<i+6])
            let wps = oui == [0,0x50,0xf2,4]
            let direct = oui == [0x50,0x6f,0x9a,9]
            guard wps || direct || oui == [0x50,0x6f,0x9a,10] else { continue }
            var j = i + 6
            while j < end {
                let h = wps ? 4 : 3
                guard end - j >= h else { return nil }
                let tag = wps ? Int(bytes[j]) * 256 + Int(bytes[j+1]) : Int(bytes[j])
                let a = Int(bytes[j+h-2]), b = Int(bytes[j+h-1])
                let n = direct ? a + b*256 : a*256 + b
                j += h
                guard n <= end-j else { return nil }
                if wps {
                    if tag == 0x1011 && n <= 32 {
                        name = String(bytes: bytes[j..<j+n], encoding: .utf8)?
                            .components(separatedBy: .controlCharacters).joined()
                    }
                } else if direct {
                    p2p = true
                    if tag == 2 && n == 2 { groupOwner = bytes[j+1] & 1 != 0 }
                } else if tag == 0 && n == 6 {
                    display = bytes[j+1] & 1 != 0
                    available = bytes[j+1] & 0x30 == 0x10
                }
                j += n
            }
        }
        guard p2p && display else { return nil }
    }
}

struct DirectGroup {
    let network: CWNetwork
    let interface: CWInterface
    let advertisement: DisplayAdvertisement
    let ssid: String
    let bssid: String
    var title: String {
        let name = advertisement.name.flatMap { $0.isEmpty ? nil : $0 } ?? ssid
        let state = !advertisement.available ? String(localized: "忙碌") : advertisement.groupOwner ? ssid : String(localized: "等待组协商")
        return "\(name)  ·  \(state)  ·  \(network.rssiValue) dBm"
    }

    static var driverEnabled: Bool {
        guard let match = IOServiceMatching("IOPCIDevice") else { return false }
        let filter = match as NSMutableDictionary
        filter[kIOPropertyMatchKey] = ["AirportItlwm-WFDSource": true]
        let device = IOServiceGetMatchingService(kIOMainPortDefault, filter)
        guard device != IO_OBJECT_NULL else { return false }
        IOObjectRelease(device)
        return true
    }

    static func discover() throws -> [DirectGroup] {
        guard let device = CWWiFiClient.shared().interface(), device.powerOn() else {
            throw DisplayError(String(localized: "请先开启 Wi-Fi。"))
        }
        var found = device.cachedScanResults() ?? []
        if driverEnabled {
            do {
                found.formUnion(try device.scanForNetworks(withSSID: Data("DIRECT-".utf8)))
            } catch {
                // An idle Sonoma adapter may have scan results but refuse a background scan.
                guard found.contains(where: { item in
                    guard let data = item.informationElementData, item.bssid != nil else { return false }
                    return DisplayAdvertisement(data) != nil
                }) else { throw error }
            }
            found.formUnion(device.cachedScanResults() ?? [])
        }
        var seen = Set<String>()
        return found.sorted {
            if $0.rssiValue == $1.rssiValue { return ($0.bssid ?? "") < ($1.bssid ?? "") }
            return $0.rssiValue > $1.rssiValue
        }.compactMap { n in
            guard let bytes = n.informationElementData, let display = DisplayAdvertisement(bytes),
                  let id = n.bssid, !id.isEmpty, seen.insert(id.lowercased()).inserted else { return nil }
            return DirectGroup(network: n, interface: device, advertisement: display,
                               ssid: n.ssid ?? "DIRECT-", bssid: id)
        }
    }

    var joined: Bool { interface.bssid()?.lowercased() == bssid.lowercased() }
    var canJoin: Bool {
        advertisement.available && advertisement.groupOwner && ssid.hasPrefix("DIRECT-") &&
            ssid.utf8.count >= 9 && network.supportsSecurity(.wpa2Personal)
    }

    func join(password: String) throws {
        if joined { return }
        guard canJoin else { throw DisplayError(String(localized: "需要一个已建立、允许密码加入的 WPA2 直连组。")) }
        guard interface.powerOn(), interface.ssidData() == nil, interface.bssid() == nil,
              interface.wlanChannel() == nil, interface.transmitRate() <= 0,
              activeRoute == nil else {
            throw DisplayError(String(localized: "网卡正在使用中，已保留当前连接。可选同网模式，或在空闲网卡上加入直连组。"))
        }
        guard (8...63).contains(password.utf8.count) else { throw DisplayError(String(localized: "请输入电视显示的 Wi-Fi Direct 密码。")) }
        try interface.associate(to: network, password: password)
    }

    var activeRoute: (local: String, peer: String?)? {
        guard let name = interface.interfaceName, let store = SCDynamicStoreCreate(nil, "EricWiFiDisplay" as CFString, nil, nil),
              let info = SCDynamicStoreCopyValue(store, "State:/Network/Interface/\(name)/IPv4" as CFString) as? [String: Any],
              let local = (info["Addresses"] as? [String])?.first else { return nil }
        let keys = SCDynamicStoreCopyKeyList(store, "State:/Network/Service/.*/IPv4" as CFString) as? [String] ?? []
        for key in keys {
            guard let v = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any],
                  v["InterfaceName"] as? String == name, let gateway = v["Router"] as? String else { continue }
            return (local, gateway)
        }
        return (local, nil)
    }
}
