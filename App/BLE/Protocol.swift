import CoreBluetooth
import CryptoKit
import Foundation

/// 仪表蓝牙协议（固件那边见 P4 方案文档 4.5 节）。UUID 是 57454d41-XXXX-4b10-8a6e-3a5a2c7e0b01，XXXX 区分各项。
enum WM {
    static func uuid(_ x: UInt16) -> CBUUID {
        CBUUID(string: String(format: "57454d41-%04x-4b10-8a6e-3a5a2c7e0b01", x))
    }

    // 主程序：设置服务，广播名 WeMate-XXXX
    static let settingsService = uuid(0x0001)
    static let info = uuid(0x0002)      // 读：hw=p4&rev=…&uid=…&ver=…&rec=…&mode=main&name=…&src=…&auth=0|1&vin=…
    static let cfg = uuid(0x0003)       // 读写（要认证）：key=value&…
    static let cmd = uuid(0x0004)       // 写：pair / upgrade / reboot
    static let status = uuid(0x0005)    // 通知：结果
    static let auth = uuid(0x0006)      // 写：pin=123456 或 tok=<32 位十六进制>
    static let disp = uuid(0x0007)      // 读写（要认证）：显示规则原文
    static let externalDevices = uuid(0x0008) // 读（要认证，可选）：外接设备
    static let disconnectLogs = uuid(0x0009) // 读（要认证）：logs 命令准备的快照

    // 恢复程序：升级服务，广播名 WeMate-XXXX-UPD
    static let upgradeService = uuid(0x0101)
    static let updInfo = uuid(0x0102)   // 读：hw=p4&rev=…&uid=…&ver=…&rec=…&mode=upd&name=…&max=…
    static let updCtrl = uuid(0x0103)   // 写 + 通知：begin/end/status → ready/got/check/write/done/err
    static let updData = uuid(0x0104)   // 无回应写：[u32 LE 偏移][数据]

    static let serverBase = "http://118.89.135.206:38489"
}

struct ExternalDevice: Identifiable {
    let source: String
    let address: String
    let rssi: Int
    let name: String

    var id: String { "\(source)/\(address)" }
    var label: String {
        if name.isEmpty { return "\(address) · \(rssi) dBm" }
        return "\(name) · \(address) · \(rssi) dBm"
    }

    static func decode(_ text: String) -> (selections: [String: String], devices: [Self]) {
        var selections: [String: String] = [:]
        var devices: [Self] = []
        var seen: Set<String> = []
        for row in text.split(separator: "\n") {
            let columns = row.split(separator: "\t", maxSplits: 4, omittingEmptySubsequences: false)
            guard columns.count >= 3, ["1", "2"].contains(columns[1]), !columns[2].isEmpty else { continue }
            let source = String(columns[1])
            let address = String(columns[2])
            if columns[0] == "S", columns.count == 3 {
                selections["extdev\(source)"] = address
            } else if columns[0] == "D", columns.count == 5, let rssi = Int(columns[3]) {
                let device = Self(source: source, address: address, rssi: rssi,
                                  name: columns[4].trimmingCharacters(in: .whitespaces))
                if seen.insert(device.id).inserted { devices.append(device) }
            }
        }
        return (selections, devices)
    }
}

/// application/x-www-form-urlencoded，值按 URL 编码；和固件网页表单同一套字段
enum FormCodec {
    static func parse(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in text.split(separator: "&", omittingEmptySubsequences: true) {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let k = kv.first else { continue }
            let raw = kv.count > 1 ? String(kv[1]) : ""
            out[String(k)] = raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? raw
        }
        return out
    }

    static func encode(_ dict: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.")
        return dict.map { k, v in
            "\(k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&")
    }
}

/// 升级包：8 字节目标 + 4 字节小端长度 + 32 字节镜像 SHA-256 + 镜像
struct WmfwPackage {
    let data: Data
    let target: String
    let imageVersion: String?

    var isMainApp: Bool { target == "WMP4APP3" }
    var isRecovery: Bool { target == "WMP4REC3" }
    var sha256Hex: String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    enum Bad: LocalizedError {
        case tooShort, target(String), length, hash
        var errorDescription: String? {
            switch self {
            case .tooShort: return "文件太小，不是升级包"
            case .target(let t): return "不是 P4 的升级包（\(t)）"
            case .length: return "升级包长度不对，可能没下载完整"
            case .hash: return "升级包校验不通过，文件损坏"
            }
        }
    }

    init(_ data: Data) throws {
        guard data.count > 44 + 288 else { throw Bad.tooShort }
        let b = [UInt8](data)
        let target = String(bytes: b[0..<8], encoding: .ascii) ?? "?"
        guard target == "WMP4APP3" || target == "WMP4REC3" else { throw Bad.target(target) }
        let len = Int(b[8]) | Int(b[9]) << 8 | Int(b[10]) << 16 | Int(b[11]) << 24
        guard len == data.count - 44, len <= (target == "WMP4APP3" ? 8 : 2) * 1024 * 1024 else { throw Bad.length }
        guard b[44] == 0xe9, b[56] == 18, b[57] == 0,
              Array(b[76..<80]) == [0x32, 0x54, 0xcd, 0xab] else { throw Bad.target(target) }
        let image = data.subdata(in: 44..<data.count)
        guard Data(SHA256.hash(data: image)) == data.subdata(in: 12..<44) else { throw Bad.hash }
        let project = String(decoding: image[80..<112].prefix { $0 != 0 }, as: UTF8.self)
        guard project == (target == "WMP4APP3" ? "tita_dashboard" : "wemate_setup") else {
            throw Bad.target(project)
        }
        self.data = data
        self.target = target
        // ESP 镜像里 esp_app_desc：镜像偏移 32 处是魔数 32 54 cd ab，版本在 48..<80
        if image.count > 80, [UInt8](image[32..<36]) == [0x32, 0x54, 0xcd, 0xab] {
            let v = image[48..<80].prefix { $0 != 0 }
            imageVersion = String(bytes: v, encoding: .utf8)
        } else {
            imageVersion = nil
        }
    }
}

/// 比较 "0.48.3" 这种版本号
func versionLess(_ a: String, _ b: String) -> Bool {
    let pa = a.split(separator: ".").map { Int($0) ?? 0 }
    let pb = b.split(separator: ".").map { Int($0) ?? 0 }
    for i in 0..<max(pa.count, pb.count) {
        let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
        if x != y { return x < y }
    }
    return false
}
