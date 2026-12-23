import Foundation

/// 连着的一台表：认证、读写设置、重启、升级
@MainActor
final class DeviceSession: ObservableObject {
    enum Phase: Equatable {
        case idle
        case connecting
        case needPin          // 表上已显示配对码，等用户输入
        case ready            // 固件，已认证
        case upgradeMode      // Boot（WeMate-XXXX-UPD），只能升级
        case failed(String)
        case done(String)     // 升级完成，表在重启
    }

    @Published var phase: Phase = .idle
    @Published var info: [String: String] = [:]
    @Published var config: [String: String] = [:]
    @Published var displayRules = ""
    @Published private(set) var externalDevices: [ExternalDevice] = []
    @Published var busy = false
    @Published var message: String?
    @Published var needsReboot = false

    @Published var upgradeProgress: Double = 0
    @Published var upgradeStage = ""
    @Published var upgrading = false
    @Published var activeTab = 0

    let ble: BLEClient
    private(set) var device: FoundDevice?

    init(ble: BLEClient) { self.ble = ble }

    /// 广播名去掉 -UPD，作为这台表的身份（令牌、升级后找回它都用它）
    var baseName: String {
        let n = device?.name ?? ""
        return n.hasSuffix("-UPD") ? String(n.dropLast(4)) : n
    }

    var firmwareVersion: String { info["ver"] ?? "" }

    var recoveryVersion: String { info["rec"] ?? "" }
    var uid: String { info["uid"] ?? "" }
    var hardwareVersion: String { info["rev"].map { "V" + $0 } ?? "—" }
    var isExt33: Bool { info["ext33"] == "1" }
    var isCarPaired: Bool { info["carpair"] == "1" }
    var validIdentity: Bool {
        guard info["hw"] == "p4", let rev = info["rev"], !rev.isEmpty,
              uid.count == 5, let id = Int(uid), (10001...99999).contains(id) else { return false }
        return true
    }

    // MARK: 连接与认证

    func open(_ dev: FoundDevice) async {
        device = dev
        phase = .connecting
        message = nil
        needsReboot = false
        do {
            try await ble.connect(dev)
            if dev.isUpgradeMode {
                info = FormCodec.parse(try await ble.readText(WM.updInfo))
                phase = .upgradeMode
                return
            }
            info = FormCodec.parse(try await ble.readText(WM.info))
            if let tok = Keychain.token(for: baseName) {
                ble.clearLines()
                try await ble.write(WM.auth, "tok=\(tok)")
                let r = try await statusLine(prefix: "auth=")
                if r == "auth=ok" {
                    try await loadSettings()
                    phase = .ready
                    return
                }
                Keychain.setToken(nil, for: baseName)
            }
            try await requestPin()
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func requestPin() async throws {
        ble.clearLines()
        try await ble.write(WM.cmd, "pair")
        _ = try await statusLine(prefix: "pin=")
        phase = .needPin
    }

    func submitPin(_ pin: String) async {
        busy = true
        defer { busy = false }
        do {
            ble.clearLines()
            try await ble.write(WM.auth, "pin=\(pin.trimmingCharacters(in: .whitespaces))")
            let r = try await statusLine(prefix: "auth=")
            guard r.hasPrefix("auth=ok") else {
                message = "配对码不对或已过期（60 秒），请重新获取"
                return
            }
            if let tok = FormCodec.parse(r)["tok"] { Keychain.setToken(tok, for: baseName) }
            try await loadSettings()
            phase = .ready
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }

    func close() {
        ble.disconnect()
        phase = .idle
        device = nil
        info = [:]
        config = [:]
        displayRules = ""
        externalDevices = []
        activeTab = 0
        upgradeProgress = 0
        upgradeStage = ""
    }

    /// 等一条以 prefix 开头的通知；途中出现 err= 就当失败
    private func statusLine(prefix: String, timeout: TimeInterval = 10) async throws -> String {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else { throw BLEError.timeout }
            let s = try await ble.nextLine(timeout: left)
            if s.hasPrefix(prefix) { return s }
            if s.hasPrefix("err=") { throw BLEError.device(Self.errText(s)) }
        }
    }

    static func errText(_ s: String) -> String {
        let why = String(s.dropFirst(4))
        switch why {
        case "busy": return "仪表忙，请稍后再试"
        case "nvs": return "仪表保存失败（存储写不进去）"
        case "display": return "显示规则格式不对"
        case "recovery": return "仪表里没有可用的Boot，不能蓝牙升级"
        case "size": return "升级包大小不对"
        case "sha": return "传输校验失败，请重试"
        case "target": return "不是这台仪表的固件"
        case "flash": return "写入失败，请重试"
        case "logs": return "仪表无法读取断连记录"
        case "cmd": return "仪表固件不认识这条指令"
        default: return why
        }
    }

    // MARK: 设置

    func readDisconnectLogs() async throws -> String {
        guard phase == .ready, !busy else { throw BLEError.device("仪表正忙或未连接") }
        guard ble.supports(WM.disconnectLogs) else {
            throw BLEError.device("请先更新仪表固件至 0.48.23 或更新版本")
        }
        busy = true
        defer { busy = false }
        let title = "WeMate 原厂蓝牙断连日志\nUID \(uid)  固件 \(firmwareVersion)\n"
        ble.clearLines()
        try await ble.write(WM.cmd, "logs")
        guard try await statusLine(prefix: "logs=") == "logs=ready" else {
            throw BLEError.device("仪表未准备好日志")
        }
        let snapshot = try await ble.readText(WM.disconnectLogs)
        return title + (try DisconnectLogs.decode(snapshot))
    }

    func loadSettings() async throws {
        if let rawInfo = try? await ble.readText(WM.info) {
            info = FormCodec.parse(rawInfo)
        }
        var values = FormCodec.parse(try await ble.readText(WM.cfg))
        let rules = ble.supports(WM.disp) ? try await ble.readText(WM.disp) : ""
        var devices: [ExternalDevice] = []
        if ble.supports(WM.externalDevices), let text = try? await ble.readText(WM.externalDevices) {
            let result = ExternalDevice.decode(text)
            values.merge(result.selections) { _, saved in saved }
            devices = result.devices
        }
        guard ble.isConnected else { throw BLEError.disconnected }
        externalDevices = devices
        config = values
        displayRules = rules
    }

    /// 只发改了的项。通用设置和显示规则用两个特征分别保存。
    func save(changes: [(String, String)], display: String?) async {
        guard !busy, !changes.isEmpty || display != nil else { return }
        busy = true
        defer { busy = false }
        var configSaved = false
        do {
            if !changes.isEmpty {
                ble.clearLines()
                try await ble.write(WM.cfg, FormCodec.encode(changes))
                let result = try await statusLine(prefix: "ok")
                configSaved = true
                // 固件在重启时把这些表盘配置加载到滚轮切换状态。
                let dialVariantKeys: Set<String> = ["ringd", "ringc", "ringp", "cmpm", "bpst"]
                if result.contains("reboot=1") || changes.contains(where: { dialVariantKeys.contains($0.0) }) {
                    needsReboot = true
                }
                try await loadSettings()
            }
            if let display {
                ble.clearLines()
                try await ble.write(WM.disp, display)
                _ = try await statusLine(prefix: "ok")
                displayRules = try await ble.readText(WM.disp)
            }
            message = needsReboot ? "已保存，部分设置重启后生效" : "已保存"
        } catch {
            let detail = error.localizedDescription
            message = configSaved ? "通用设置已保存，后续操作失败。\(detail)" : detail
        }
    }

    func reboot() async {
        do {
            ble.clearLines()
            try await ble.write(WM.cmd, "reboot")
            message = "仪表正在重启"
            needsReboot = false
        } catch {
            message = error.localizedDescription
        }
        close()
    }

    /// 一次性切入设备与按键检测页，不改动「开机进入诊断页」开关
    func enterDiagnostics() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            ble.clearLines()
            try await ble.write(WM.cmd, "diag")
            _ = try await statusLine(prefix: "ok")
            message = "仪表已切入硬件检测页，按中键返回表盘"
        } catch {
            message = error.localizedDescription
        }
    }

    func enterWifiSetup() async {
        do {
            ble.clearLines()
            try await ble.write(WM.cmd, "setup")
            _ = try? await statusLine(prefix: "setup", timeout: 3)
            message = "仪表正在重启进入 WiFi 设置"
        } catch {
            message = error.localizedDescription
        }
        close()
    }

    func clearZeroToHundred() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            ble.clearLines()
            try await ble.write(WM.cmd, "zbclear")
            _ = try await statusLine(prefix: "ok")
            message = "零百纪录已清空"
        } catch {
            message = error.localizedDescription
        }
    }

    /// 33 字节原厂非凡模块：触发车机蓝牙辅助刷卡配对（与原厂蓝牙直连共用配对信息）
    func startCarPair() async {
        guard phase == .ready, !busy else { return }
        busy = true
        message = "正在连接车机蓝牙…"
        defer { busy = false }
        do {
            ble.clearLines()
            try await ble.write(WM.cmd, "carpair")
            let deadline = Date().addingTimeInterval(65)
            while true {
                let left = deadline.timeIntervalSinceNow
                guard left > 0 else {
                    throw BLEError.device("等待刷卡超时，请确认车辆已唤醒并靠近车机后重试")
                }
                let line = try await ble.nextLine(timeout: left)
                if line.hasPrefix("err=") { throw BLEError.device(Self.errText(line)) }
                guard line.hasPrefix("carpair=") else { continue }
                let st = String(line.dropFirst(8))
                switch st {
                case "connecting":
                    message = "正在连接车机蓝牙…"
                case "tap":
                    message = "请在车机弹窗后刷钥匙卡…"
                case "ok":
                    try await loadSettings()
                    message = "车机蓝牙辅助配对成功！配对信息已与原厂蓝牙直连共用。"
                    return
                case "novin":
                    throw BLEError.device("尚未获取到车辆 VIN，请先唤醒车辆或在上方填写 VIN 后保存")
                case "timeout":
                    throw BLEError.device("等待刷卡超时，请确认车辆已唤醒并靠近车机后重试")
                default:
                    throw BLEError.device("当前无法启动车机蓝牙辅助配对（\(st)）")
                }
            }
        } catch BLEError.timeout {
            message = "等待刷卡超时，请确认车辆已唤醒并靠近车机后重试"
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: 升级

    /// 整个升级：固件先发 upgrade 等它重启进Boot，再传包
    func upgrade(_ pkg: WmfwPackage) async {
        guard !upgrading else { return }
        guard validIdentity else { message = "无法确认 P4 硬件版本或 UID"; return }
        let expectedUID = uid
        let expectedHardware = hardwareVersion
        upgrading = true
        upgradeProgress = 0
        message = nil
        defer { upgrading = false }
        let name = baseName
        do {
            if phase != .upgradeMode {
                upgradeStage = "让仪表进入升级模式…"
                ble.clearLines()
                do {
                    try await ble.write(WM.cmd, "upgrade")
                    // 回 upgrading 后它就重启了，通知可能来不及到：仅仪表明确报错（如 err=recovery）才中止
                    _ = try await statusLine(prefix: "upgrading", timeout: 4)
                } catch let BLEError.device(msg) {
                    throw BLEError.device(msg)
                } catch {
                    // 写响应或通知被表重启打断属正常现象，直接进入扫 -UPD 重连
                }
                ble.disconnect()
                upgradeStage = "等仪表重启进入升级模式…"
                try? await Task.sleep(nanoseconds: 1_500_000_000)

                let deadline = Date().addingTimeInterval(55)
                var connectedUpd = false
                var lastErr: Error?
                while Date() < deadline {
                    let left = deadline.timeIntervalSinceNow
                    guard left > 0 else { break }
                    let scanStart = Date()
                    do {
                        let dev = try await ble.waitForDevice(timeout: min(15, left), since: scanStart) {
                            $0.isUpgradeMode && (name.isEmpty || $0.name.hasPrefix(name))
                        }
                        device = dev
                        upgradeStage = "连接升级模式…"
                        try await ble.connect(dev)
                        info = FormCodec.parse(try await ble.readText(WM.updInfo))
                        phase = .upgradeMode
                        connectedUpd = true
                        break
                    } catch {
                        ble.disconnect()
                        lastErr = error
                        upgradeStage = "等待升级模式重连…"
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                    }
                }
                if !connectedUpd {
                    throw lastErr ?? BLEError.notFound
                }
            }
            guard validIdentity, uid == expectedUID, hardwareVersion == expectedHardware else {
                ble.disconnect()
                phase = .failed("升级模式的仪表身份不一致，已停止传输")
                return
            }
            try await sendPackage(pkg)
            await reconnectAfterUpgrade(pkg, baseName: name, expectedUID: expectedUID, expectedHardware: expectedHardware)
        } catch {
            upgradeStage = "升级失败"
            message = error.localizedDescription
        }
    }

    private func reconnectAfterUpgrade(_ pkg: WmfwPackage, baseName: String,
                                       expectedUID: String, expectedHardware: String) async {
        let what = pkg.isRecovery ? "Boot" : "固件"
        let verText = pkg.imageVersion.map { " \($0)" } ?? ""
        ble.disconnect()
        upgradeStage = "升级完成，等待仪表重启并重连…"
        try? await Task.sleep(nanoseconds: 1_500_000_000)

        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline {
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else { break }
            let scanStart = Date()
            do {
                let dev = try await ble.waitForDevice(timeout: min(12, left), since: scanStart) {
                    !$0.isUpgradeMode && (baseName.isEmpty || $0.name == baseName)
                }
                device = dev
                upgradeStage = "发现仪表，正在重新连接…"
                try await ble.connect(dev)
                let parsed = FormCodec.parse(try await ble.readText(WM.info))
                info = parsed
                guard validIdentity, uid == expectedUID, hardwareVersion == expectedHardware else {
                    ble.disconnect()
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    continue
                }

                let targetVer = pkg.imageVersion ?? ""
                let waitEnd = min(deadline, Date().addingTimeInterval(12))
                while !targetVer.isEmpty,
                      (pkg.isRecovery ? recoveryVersion : firmwareVersion) != targetVer,
                      Date() < waitEnd, ble.isConnected {
                    upgradeStage = "仪表正在完成安装，刷新版本…"
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard ble.isConnected else { break }
                    if let raw = try? await ble.readText(WM.info) {
                        let refreshed = FormCodec.parse(raw)
                        if refreshed["uid"] == expectedUID { info = refreshed }
                    }
                }
                guard ble.isConnected else {
                    ble.disconnect()
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    continue
                }

                let currentVer = pkg.isRecovery ? recoveryVersion : firmwareVersion
                let matched = targetVer.isEmpty || currentVer == targetVer
                if let tok = Keychain.token(for: baseName) {
                    ble.clearLines()
                    try await ble.write(WM.auth, "tok=\(tok)")
                    let r = try await statusLine(prefix: "auth=")
                    if r == "auth=ok" {
                        try await loadSettings()
                        activeTab = 1
                        upgradeProgress = 0
                        upgradeStage = ""
                        phase = .ready
                        message = matched
                            ? "\(what)\(verText) 升级成功，已自动重连并刷新版本。"
                            : "\(what)\(verText) 已写入并重连。当前显示为 \(currentVer)，若主固件较旧，请重启仪表一次后刷新。"
                        return
                    }
                    Keychain.setToken(nil, for: baseName)
                }
                try await requestPin()
                upgradeProgress = 0
                upgradeStage = ""
                message = matched
                    ? "\(what)\(verText) 升级成功，请输入配对码继续连接。"
                    : "\(what)\(verText) 已写入完成，请输入配对码连接仪表。"
                return
            } catch {
                ble.disconnect()
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
        ble.disconnect()
        upgradeStage = "\(what)\(verText) 升级完成"
        phase = .done("\(what)\(verText) 已写入完成，未能自动重连。\n请返回列表重新连接查看新版本。")
    }

    private func sendPackage(_ pkg: WmfwPackage) async throws {
        let data = pkg.data
        let total = data.count
        upgradeStage = "开始传输…"
        ble.clearLines()
        try await ble.write(WM.updCtrl, "begin \(total) \(pkg.sha256Hex)")
        let r = try await statusLine(prefix: "ready")
        _ = r
        let step = max(20, min(240, ble.maxFastWrite - 4))   // 固件一包最多收 256 字节数据
        let ackEvery = 32768
        var off = 0
        var acked = 0
        let t0 = Date()
        while acked < total {
            let limit = min(total, (acked / ackEvery + 1) * ackEvery)
            while off < limit {
                let n = min(step, limit - off)
                var pkt = Data(count: 4)
                pkt[0] = UInt8(off & 0xFF); pkt[1] = UInt8(off >> 8 & 0xFF)
                pkt[2] = UInt8(off >> 16 & 0xFF); pkt[3] = UInt8(off >> 24 & 0xFF)
                pkt.append(data.subdata(in: off..<(off + n)))
                try await ble.writeFast(WM.updData, pkt)
                off += n
            }
            // 等确认；5 秒没等到就问一下它收到哪了
            var got: Int?
            for attempt in 0..<4 {
                do {
                    let s = try await statusLine(prefix: "got ", timeout: 5)
                    got = Int(s.dropFirst(4))
                    break
                } catch BLEError.timeout {
                    if attempt == 3 { throw BLEError.timeout }
                    try await ble.write(WM.updCtrl, "status")
                }
            }
            guard let g = got else { throw BLEError.timeout }
            acked = g
            if acked != off { off = acked }   // 中间丢了：从它说的地方重发
            upgradeProgress = Double(acked) / Double(total) * 0.8
            let kbps = Double(acked) / 1024 / max(0.1, Date().timeIntervalSince(t0))
            upgradeStage = String(format: "传输中 %d%%  %.1f KB/s", acked * 100 / total, kbps)
        }
        try await ble.write(WM.updCtrl, "end")
        while true {
            let s = try await ble.nextLine(timeout: 120)
            if s == "check" {
                upgradeStage = "仪表校验中…"
            } else if s.hasPrefix("write ") {
                let pct = Double(s.dropFirst(6)) ?? 0
                upgradeProgress = 0.8 + pct / 500
                upgradeStage = "写入中 \(Int(pct))%"
            } else if s == "done" {
                upgradeProgress = 1
                return
            } else if s.hasPrefix("err=") {
                throw BLEError.device(Self.errText(s))
            }
        }
    }
}
