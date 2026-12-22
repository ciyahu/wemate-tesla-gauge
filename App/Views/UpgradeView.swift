import CryptoKit
import SwiftUI
import UniformTypeIdentifiers
import UIKit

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
    private enum CheckState {
        case idle
        case checking
        case upToDate
        case available(UpdateInfo, String?)
        case failed(String)
    }

    @EnvironmentObject var session: DeviceSession
    @State private var mainState: CheckState = .idle
    @State private var bootState: CheckState = .idle
    @State private var downloadingTarget: String?
    @State private var picking = false
    @State private var localBoot = false
    @State private var pickerUID = ""
    @State private var fileError: String?
    @State private var localReady = false
    @State private var pending: WmfwPackage?
    @State private var pendingName = ""
    @State private var confirming = false
    @State private var pendingUID = ""

    private var actionBusy: Bool { downloadingTarget != nil || session.upgrading }
    private var checkKey: String { "\(session.uid)|\(session.firmwareVersion)|\(session.recoveryVersion)|\(session.validIdentity)" }

    var body: some View {
        Form {
            Section {
                InfoRow(title: "硬件版本", value: session.hardwareVersion)
                InfoRow(title: "UID", value: session.uid)
                InfoRow(title: "固件", value: session.firmwareVersion.isEmpty ? "未检测到" : session.firmwareVersion)
                InfoRow(title: "Boot", value: session.recoveryVersion.isEmpty ? "未检测到" : session.recoveryVersion)
                if !session.validIdentity {
                    Text("无法确认 P4 硬件版本或 UID，升级已停用。").foregroundStyle(.red)
                }
                if session.phase == .upgradeMode {
                    Text("仪表处于升级模式，只能升级。5 分钟没人连接会自动回到固件。")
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
                updateRow(title: "固件", current: session.firmwareVersion, target: "main", state: mainState)
                updateRow(title: "Boot", current: session.recoveryVersion, target: "recovery", state: bootState)
                Button("重新检查更新") {
                    Task { await checkAll() }
                }
                .disabled(actionBusy || !session.validIdentity)
            } header: {
                Text("在线升级")
            } footer: {
                Text("固件负责表盘，Boot 负责 WiFi 设置和蓝牙升级。进入页面自动检查更新，每次更新一项，升级完成后会自动尝试重连并刷新版本。升级期间请保持供电。")
            }

            Section {
                ForEach([false, true], id: \.self) { isBoot in
                    Button(isBoot ? "选择 Boot 文件…" : "选择固件文件…") {
                        localBoot = isBoot
                        pickerUID = session.uid
                        fileError = nil
                        localReady = false
                        pending = nil
                        picking = true
                    }
                    .disabled(actionBusy || !session.validIdentity)
                }
                if let error = fileError {
                    Text(error).foregroundStyle(.red)
                }
                if localReady, let pkg = pending {
                    Text(pendingName).font(.subheadline)
                    Button("升级\(pkg.isRecovery ? " Boot " : "固件 ")\(pkg.imageVersion ?? "")") {
                        confirming = true
                    }
                    .disabled(actionBusy || !session.validIdentity)
                }
            } header: {
                Text("手动升级")
            } footer: {
                Text("请先解压 RAR，将 .wmfw 文件保存到“文件”App。固件选 firmware，Boot 选 boot。校验通过后再确认升级。")
            }

            if let m = session.message {
                Section { Text(m) }
            }
        }
        .task(id: checkKey) {
            await checkAll()
        }
        .sheet(isPresented: $picking) {
            PackagePicker { url in
                if let url { loadFile(url) }
                picking = false
            }
        }
        .confirmationDialog(confirmTitle, isPresented: $confirming,
                            titleVisibility: .visible) {
            Button("开始升级", role: .destructive) {
                if let p = pending {
                    pending = nil
                    localReady = false
                    guard session.validIdentity, pendingUID == session.uid else {
                        session.message = "连接的仪表已改变，请重新选择升级包"
                        return
                    }
                    Task {
                        await session.upgrade(p)
                        await checkAll()
                    }
                }
            }
            Button("取消", role: .cancel) { if !localReady { pending = nil } }
        }
    }

    @ViewBuilder
    private func updateRow(title: String, current: String, target: String, state: CheckState) -> some View {
        let isDownloading = downloadingTarget == target
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(title).font(.headline)
                    Text(current.isEmpty ? "未检测到" : current)
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                switch state {
                case .idle, .checking:
                    Text("正在检查更新…").font(.caption).foregroundStyle(.secondary)
                case .upToDate:
                    Text("已是最新版本").font(.caption).foregroundStyle(.secondary)
                case let .available(u, sourceNote):
                    let sizeText = u.size.map { String(format: "%.1f MB", Double($0) / 1_048_576) }
                    let parts = [sizeText, u.notes?.isEmpty == false ? u.notes : nil, sourceNote].compactMap { $0 }
                    if !parts.isEmpty {
                        Text(parts.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("发现新版本 \(u.version ?? "")").font(.caption).foregroundStyle(.secondary)
                    }
                case let .failed(err):
                    Text("检查失败：\(err)").font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 8)
            switch state {
            case .idle, .checking:
                ProgressView()
            case let .available(u, _):
                Button {
                    Task { await downloadAndUpgrade(u, isBoot: target == "recovery") }
                } label: {
                    if isDownloading {
                        ProgressView().tint(.white)
                    } else {
                        Text("更新 \(u.version ?? "")").monospacedDigit()
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(actionBusy || !session.validIdentity)
            case .upToDate:
                Button("已是最新") {}
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(true)
            case .failed:
                Button("暂无更新") {}
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(true)
            }
        }
        .padding(.vertical, 2)
    }

    private var confirmTitle: String {
        guard let p = pending else { return "" }
        let what = p.isRecovery ? "Boot" : "固件"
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

    private func checkAll() async {
        guard session.validIdentity else {
            mainState = .idle
            bootState = .idle
            return
        }
        mainState = .checking
        bootState = .checking
        let fw = session.firmwareVersion
        let rec = session.recoveryVersion
        async let mainResult = checkTarget(recovery: false, current: fw)
        async let bootResult = checkTarget(recovery: true, current: rec)
        let (m, b) = await (mainResult, bootResult)
        mainState = m
        bootState = b
    }

    private func checkTarget(recovery isBoot: Bool, current: String) async -> CheckState {
        guard !current.isEmpty else { return .failed("未检测到当前版本") }
        let target = isBoot ? "recovery" : "main"
        var c = URLComponents(string: WM.serverBase + "/api/p4/check")!
        c.queryItems = [
            URLQueryItem(name: "ver", value: current),
            URLQueryItem(name: "hw", value: "p4"),
            URLQueryItem(name: "target", value: target),
        ]
        do {
            if let u = try? await fetch(UpdateInfo.self, from: c.url!),
               u.target == target, u.update || u.latest != nil {
                return u.update ? .available(u, nil) : .upToDate
            }
            let mirror = URL(string: "https://github.com/ciyahu/wemate-tesla-gauge/releases/latest/download/p4.json")!
            let releases = try await fetch([String: UpdateInfo].self, from: mirror)
            guard let u = releases[target], u.target == target, let version = u.version,
                  u.update, u.url?.hasPrefix("https://github.com/ciyahu/wemate-tesla-gauge/releases/download/") == true
            else { throw URLError(.badServerResponse) }
            if versionLess(current, version) {
                return .available(u, "GitHub")
            }
            return .upToDate
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func downloadAndUpgrade(_ u: UpdateInfo, isBoot: Bool) async {
        guard let path = u.url, let url = URL(string: path.hasPrefix("http") ? path : WM.serverBase + path) else { return }
        let uid = session.uid
        downloadingTarget = isBoot ? "recovery" : "main"
        defer { downloadingTarget = nil }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  uid == session.uid else { throw URLError(.badServerResponse) }
            guard let size = u.size, size == data.count else { throw WmfwPackage.Bad.length }
            let got = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard got == u.sha256?.lowercased() else { throw WmfwPackage.Bad.hash }
            let pkg = try WmfwPackage(data)
            guard pkg.isRecovery == isBoot, let version = u.version, pkg.imageVersion == version
            else { throw WmfwPackage.Bad.target(pkg.target) }
            localReady = false
            fileError = nil
            pendingName = url.lastPathComponent
            pendingUID = session.uid
            pending = pkg
            confirming = true
        } catch {
            session.message = "下载失败：\(error.localizedDescription)"
        }
    }

    // Read the imported copy before the picker releases it. Keep confirmation
    // user-initiated so it never races the picker dismissal.
    private func loadFile(_ url: URL) {
        guard session.validIdentity, pickerUID == session.uid else {
            fileError = "连接的仪表已改变，请重新选择升级包。"
            return
        }
        do {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let limit = 8 * 1024 * 1024 + 44
            let data = try file.read(upToCount: limit + 1) ?? Data()
            guard data.count <= limit else { throw WmfwPackage.Bad.length }
            let pkg = try WmfwPackage(data)
            guard pkg.isRecovery == localBoot else {
                fileError = localBoot ? "选到了固件，请选择 Boot 升级包。" : "选到了 Boot，请选择固件升级包。"
                return
            }
            pendingName = url.lastPathComponent
            pendingUID = pickerUID
            pending = pkg
            localReady = true
        } catch {
            fileError = "无法导入：\(error.localizedDescription)。请先解压，再选择 .wmfw 文件。"
        }
    }
}

private struct PackagePicker: UIViewControllerRepresentable {
    let finished: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finished) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // Some cloud providers expose wmfw as generic data. Verify the bytes
        // instead of depending on the provider's filename or type metadata.
        let type = UTType(exportedAs: "local.wemate.wmfw", conformingTo: .data)
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [type, .data], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let finish: (URL?) -> Void
        init(_ finish: @escaping (URL?) -> Void) { self.finish = finish }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finish(urls.first)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }
    }
}
