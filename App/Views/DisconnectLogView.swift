import Foundation
import SwiftUI

enum DisconnectLogs {
    static func decode(_ value: String) throws -> String {
        guard value.hasPrefix("v1:"),
              let data = Data(base64Encoded: String(value.dropFirst(3))),
              data.count <= 320, data.count % 20 == 0 else {
            throw BLEError.device("仪表返回的断连日志不完整，请重试")
        }
        guard !data.isEmpty else { return "暂无断连记录。\n" }
        let bytes = Array(data)
        func word(_ index: Int) -> UInt32 {
            UInt32(bytes[index]) | (UInt32(bytes[index + 1]) << 8)
        }
        func dword(_ index: Int) -> UInt32 {
            word(index) | (word(index + 2) << 16)
        }
        var report = ""
        for i in stride(from: 0, to: data.count, by: 20) {
            let reason = dword(i + 8)
            let interval = word(i + 12) * 125
            let millis = String(format: "%u.%02u", interval / 100, interval % 100)
            let local = bytes[i + 18] == 0 ? "" : "  固件主动重连"
            let detail = formatDetail(bytes[i + 19])
            report += "开机 #\(dword(i)) +\(dword(i + 4))s  reason=\(Int32(bitPattern: reason)) (0x\(String(reason, radix: 16, uppercase: true)))  间隔 \(millis) ms  延迟 \(word(i + 14))  监督超时 \(word(i + 16) * 10) ms\(local)\(detail)\n"
        }
        return report
    }

    private static func formatDetail(_ detail: UInt8) -> String {
        if detail == 0 { return "" }
        if (detail & 0x80) != 0 { return " (写失败 status=\(detail & 0x7F))" }
        switch detail {
        case 1: return " (写超时)"
        case 2: return " (重连超时)"
        case 3: return " (主动切换/辅助)"
        default: return " (detail=\(detail))"
        }
    }
}

struct DisconnectLogView: View {
    @EnvironmentObject private var session: DeviceSession
    @State private var report: String?
    @State private var file: URL?
    @State private var errorText: String?

    var body: some View {
        List {
            Section("原厂蓝牙断连") {
                Button("读取仪表日志") {
                    Task {
                        errorText = nil
                        report = nil
                        file = nil
                        do {
                            let text = try await session.readDisconnectLogs()
                            report = text
                            let name = "WeMate-\(Int(Date().timeIntervalSince1970 * 1000)).txt"
                            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                            try text.write(to: url, atomically: true, encoding: .utf8)
                            file = url
                        } catch {
                            errorText = error.localizedDescription
                        }
                    }
                }
                .disabled(session.busy)
                if session.busy { ProgressView() }
                if let file { ShareLink(item: file) { Label("分享 TXT", systemImage: "square.and.arrow.up") } }
                if let errorText { Text(errorText).foregroundStyle(.secondary) }
            }
            if let report {
                Section("日志内容") {
                    Text(report).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                }
            }
        }
    }
}
