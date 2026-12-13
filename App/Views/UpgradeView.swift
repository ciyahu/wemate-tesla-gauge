import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

/// 服务器回的检查结果（见 P4适配/server/update_server.py）
struct UpdateInfo: Decodable {
    let target: String?
    let update: Bool
    let latest: String?
    let version: String?
    let url: String?
    let size: Int?
    let sha256: String?
    let notes: String?
}

struct UpgradeView: View {
    @EnvironmentObject var session: DeviceSession
    @State private var recovery = false
    private var busy: Bool { checking || downloading || session.upgrading }
    @State private var checking = false
    @State private var available: UpdateInfo?
    @State private var checkText: String?
    @State private var downloading = false
    @State private var picking = false
    @State private var pending: WmfwPackage?
    @State private var pendingName = ""
    @State private var confirming = false
    @State private var pendingUID = ""

    var body: some View {
        Form {
            Section {
                InfoRow(title: "硬件版本", value: session.hardwareVersion)
                InfoRow(title: "UID", value: session.uid)
                InfoRow(title: "主程序", value: session.firmwareVersion.isEmpty ? "未检测到" : session.firmwareVersion)
                InfoRow(title: "恢复程序", value: session.recoveryVersion.isEmpty ? "未检测到" : session.recoveryVersion)
                if !session.validIdentity {
                    Text("无法确认 P4 硬件版本或 UID，升级已停用。").foregroundStyle(.red)
                }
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
                Picker("升级目标", selection: $recovery) {
                    Text("主程序").tag(false)
                    Text("恢复程序").tag(true)
                }
                .pickerStyle(.segmented)
                .disabled(busy)
                .onChange(of: recovery) { _ in
                    available = nil
                    checkText = nil
                }
                Button {
                    Task { await check() }
                } label: {
                    HStack {
                        Text("检查更新")
                        Spacer()
                        if checking { ProgressView() }
                    }
                }
                .disabled(busy || !session.validIdentity)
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
                Text("用手机的网络从服务器下载，再经蓝牙传给仪表。两种硬件共用升级包。更新恢复程序时请保持供电。")
            }

            Section {
                Button("选择 .wmfw 文件…") { picking = true }
                    .disabled(busy || !session.validIdentity)
            } header: {
                Text("从文件升级")
            } footer: {
                Text("可以是自己编译的固件，校验文件完整性和程序类型。")
            }

            if let m = session.message {
                Section { Text(m) }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data, .item]) { result in
            loadFile(result)
        }
        .confirmationDialog(confirmTitle, isPresented: $confirming,
                            titleVisibility: .visible) {
            Button("开始升级", role: .destructive) {
                if let p = pending {
                    pending = nil
                    guard pendingUID == session.uid else {
                        session.message = "连接的仪表已改变，请重新选择升级包"
                        return
                    }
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

    private func fetch<T: Decodable>(_ type: T.Type, from url: URL) async throws -> T {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        req.timeoutInterval = 12
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(type, from: data)
    }

    private func check() async {
        checking = true
        defer { checking = false }
        available = nil
        checkText = nil
        var c = URLComponents(string: WM.serverBase + "/api/p4/check")!
        c.queryItems = [URLQueryItem(name: "ver", value: recovery ? session.recoveryVersion : session.firmwareVersion),
                        URLQueryItem(name: "hw", value: "p4"),
                        URLQueryItem(name: "target", value: recovery ? "recovery" : "main")]
        do {
            let target = recovery ? "recovery" : "main"
            if let u = try? await fetch(UpdateInfo.self, from: c.url!),
               u.target == target, u.update || u.latest != nil {
                if u.update { available = u } else { checkText = "没有更新版本" }
                return
            }
            // An empty catalogue or an unavailable server can use the public release mirror.
            let mirror = URL(string: "https://github.com/ciyahu/wemate-tesla-gauge/releases/latest/download/p4.json")!
            let releases = try await fetch([String: UpdateInfo].self, from: mirror)
            guard let u = releases[target], u.target == target, let version = u.version,
                  u.update, u.url?.hasPrefix("https://github.com/ciyahu/wemate-tesla-gauge/releases/download/") == true
            else { throw URLError(.badServerResponse) }
            if versionLess(recovery ? session.recoveryVersion : session.firmwareVersion, version) {
                available = u
                checkText = "下载来源为 GitHub Releases"
            } else {
                checkText = "没有更新版本"
            }
        } catch {
            checkText = "检查失败：\(error.localizedDescription)"
        }
    }

    private func downloadAndUpgrade(_ u: UpdateInfo) async {
        guard let path = u.url, let url = URL(string: path.hasPrefix("http") ? path : WM.serverBase + path) else { return }
        let uid = session.uid
        downloading = true
        defer { downloading = false }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  uid == session.uid else { throw URLError(.badServerResponse) }
            guard let size = u.size, size == data.count else { throw WmfwPackage.Bad.length }
            let got = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard got == u.sha256?.lowercased() else { throw WmfwPackage.Bad.hash }
            let pkg = try WmfwPackage(data)
            guard pkg.isRecovery == recovery, let version = u.version, pkg.imageVersion == version
            else { throw WmfwPackage.Bad.target(pkg.target) }
            pendingName = url.lastPathComponent
            pendingUID = session.uid
            pending = pkg
            confirming = true
        } catch {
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
            pendingUID = session.uid
            pending = pkg
            confirming = true
        } catch {
            session.message = error.localizedDescription
        }
    }
}
