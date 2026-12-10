import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

/// 服务器回的检查结果（见 P4适配/server/update_server.py）
struct UpdateInfo: Decodable {
    let update: Bool
    let version: String?
    let url: String?
    let size: Int?
    let sha256: String?
    let notes: String?
}

struct UpgradeView: View {
    @EnvironmentObject var session: DeviceSession
    @State private var checking = false
    @State private var available: UpdateInfo?
    @State private var checkText: String?
    @State private var downloading = false
    @State private var picking = false
    @State private var pending: WmfwPackage?
    @State private var pendingName = ""

    var body: some View {
        Form {
            Section {
                InfoRow(title: "当前固件", value: session.firmwareVersion)
                if session.phase == .upgradeMode {
                    Text("仪表处于升级模式，只能升级。5 分钟没人连接会自动回到主程序。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            if session.upgrading || session.upgradeProgress > 0 {
                Section("升级进度") {
                    ProgressView(value: session.upgradeProgress)
                    Text(session.upgradeStage).font(.subheadline).monospacedDigit()
                    if session.upgrading {
                        Text("升级过程中请让手机靠近仪表、不要锁屏，仪表不要断电。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Button {
                    Task { await check() }
                } label: {
                    HStack {
                        Text("检查更新")
                        Spacer()
                        if checking { ProgressView() }
                    }
                }
                .disabled(checking || session.upgrading || session.firmwareVersion.isEmpty)
                if let t = checkText { Text(t).font(.subheadline).foregroundStyle(.secondary) }
                if let u = available, u.update, let v = u.version {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("新版本 \(v)").font(.headline)
                        if let n = u.notes, !n.isEmpty { Text(n).font(.subheadline).foregroundStyle(.secondary) }
                        if let s = u.size { Text(String(format: "%.1f MB", Double(s) / 1_048_576)).font(.caption).foregroundStyle(.secondary) }
                    }
                    Button {
                        Task { await downloadAndUpgrade(u) }
                    } label: {
                        HStack {
                            Text(downloading ? "下载中…" : "下载并升级")
                            Spacer()
                            if downloading { ProgressView() }
                        }
                    }
                    .disabled(downloading || session.upgrading)
                }
            } header: {
                Text("在线升级")
            } footer: {
                Text("用手机的网络从服务器下载，再经蓝牙传给仪表。只升级主程序，不动 C5。")
            }

            Section {
                Button("选择 .wmfw 文件…") { picking = true }
                    .disabled(session.upgrading)
            } header: {
                Text("从文件升级")
            } footer: {
                Text("可以是自己编译的固件，只校验文件完整性。")
            }

            if let m = session.message {
                Section { Text(m) }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data, .item]) { result in
            loadFile(result)
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible) {
            Button("开始升级", role: .destructive) {
                if let p = pending {
                    pending = nil
                    Task { await session.upgrade(p) }
                }
            }
            Button("取消", role: .cancel) { pending = nil }
        }
    }

    private var confirmTitle: String {
        guard let p = pending else { return "" }
        let what = p.isRecovery ? "恢复程序" : "主程序"
        let ver = p.imageVersion.map { " \($0)" } ?? ""
        return "把\(what)\(ver)（\(pendingName)）写进仪表？"
    }

    private func check() async {
        checking = true
        defer { checking = false }
        available = nil
        checkText = nil
        var c = URLComponents(string: WM.serverBase + "/api/p4/check")!
        c.queryItems = [URLQueryItem(name: "ver", value: session.firmwareVersion),
                        URLQueryItem(name: "hw", value: session.info["hw"] ?? "p4")]
        do {
            var req = URLRequest(url: c.url!)
            req.timeoutInterval = 15
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let u = try JSONDecoder().decode(UpdateInfo.self, from: data)
            if u.update { available = u } else { checkText = "已经是最新版本" }
        } catch {
            checkText = "检查失败：\(error.localizedDescription)"
        }
    }

    private func downloadAndUpgrade(_ u: UpdateInfo) async {
        guard let path = u.url, let url = URL(string: path.hasPrefix("http") ? path : WM.serverBase + path) else { return }
        downloading = true
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            downloading = false
            if let s = u.size, s != data.count { throw WmfwPackage.Bad.length }
            if let h = u.sha256 {
                let got = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                if got.lowercased() != h.lowercased() { throw WmfwPackage.Bad.hash }
            }
            let pkg = try WmfwPackage(data)
            await session.upgrade(pkg)
        } catch {
            downloading = false
            session.message = "下载失败：\(error.localizedDescription)"
        }
    }

    private func loadFile(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let pkg = try WmfwPackage(try Data(contentsOf: url))
            pendingName = url.lastPathComponent
            pending = pkg
        } catch {
            session.message = error.localizedDescription
        }
    }
}
