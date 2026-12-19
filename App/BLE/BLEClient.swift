import CoreBluetooth
import Foundation

/// 扫到的仪表：主程序（WeMate-XXXX）或者已经在升级模式（WeMate-XXXX-UPD）
struct FoundDevice: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
    var isUpgradeMode: Bool
    var lastSeen: Date
}

enum BLEError: LocalizedError {
    case off, timeout, disconnected, notFound, missing(String), device(String)
    var errorDescription: String? {
        switch self {
        case .off: return "蓝牙没打开或没授权"
        case .timeout: return "仪表没有回应（超时）"
        case .disconnected: return "蓝牙连接断开了"
        case .notFound: return "没找到仪表"
        case .missing(let what): return "仪表固件不支持（缺少 \(what)）"
        case .device(let msg): return msg
        }
    }
}

/// CoreBluetooth 包一层：所有回调都在主线程，对外是 async 接口。
/// 通知（主程序 STATUS、恢复程序 CTRL）进同一个行队列，用 nextLine 按顺序取。
@MainActor
final class BLEClient: NSObject, ObservableObject {
    @Published private(set) var powered = false
    @Published private(set) var found: [FoundDevice] = []
    @Published private(set) var connectedName: String?
    @Published private(set) var scanning = false

    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var current: CBPeripheral?
    private var chars: [CBUUID: CBCharacteristic] = [:]

    private var lines: [String] = []
    private var waiters: [String: (id: Int, done: (Result<Any, Error>) -> Void)] = [:]
    private var nextWaiterId = 0
    private var writeReadyWaiter: CheckedContinuation<Void, Never>?

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: 等待工具

    /// 登记一个等待，start 里发起操作；回调里用 finish(key) 结束。超时自动失败。
    private func wait<T>(_ key: String, timeout: TimeInterval, start: () -> Void) async throws -> T {
        let any: Any = try await withCheckedThrowingContinuation { (c: CheckedContinuation<Any, Error>) in
            if let old = waiters.removeValue(forKey: key) { old.done(.failure(BLEError.timeout)) }
            nextWaiterId += 1
            let id = nextWaiterId
            waiters[key] = (id, { c.resume(with: $0) })
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard let self, let w = self.waiters[key], w.id == id else { return }
                self.waiters.removeValue(forKey: key)
                w.done(.failure(BLEError.timeout))
            }
            start()
        }
        guard let v = any as? T else { throw BLEError.device("内部类型错误") }
        return v
    }

    private func finish(_ key: String, _ r: Result<Any, Error>) {
        waiters.removeValue(forKey: key)?.done(r)
    }

    private func failAll(_ e: Error) {
        let all = waiters
        waiters.removeAll()
        for (_, w) in all { w.done(.failure(e)) }
        writeReadyWaiter?.resume()
        writeReadyWaiter = nil
    }

    // MARK: 扫描

    func startScan() {
        guard powered else { return }
        scanning = true
        central.scanForPeripherals(withServices: [WM.settingsService, WM.upgradeService],
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func stopScan() {
        scanning = false
        central.stopScan()
    }

    /// 等一个满足条件的设备出现（升级时等表重启进升级模式或重启回主程序用）
    func waitForDevice(timeout: TimeInterval, since: Date? = nil,
                       where match: @escaping (FoundDevice) -> Bool) async throws -> FoundDevice {
        if !scanning { startScan() }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let minSeen = since ?? Date().addingTimeInterval(-3)
            if let d = found.first(where: { match($0) && $0.lastSeen >= minSeen }) { return d }
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        throw BLEError.notFound
    }

    // MARK: 连接

    func connect(_ dev: FoundDevice) async throws {
        guard powered else { throw BLEError.off }
        guard let p = peripherals[dev.id] else { throw BLEError.notFound }
        disconnect()
        stopScan()
        current = p
        p.delegate = self
        lines.removeAll()
        chars.removeAll()
        let _: Bool = try await wait("connect", timeout: 15) { central.connect(p) }
        let _: Bool = try await wait("services", timeout: 10) {
            p.discoverServices([WM.settingsService, WM.upgradeService])
        }
        for s in p.services ?? [] {
            let _: Bool = try await wait("chars", timeout: 10) { p.discoverCharacteristics(nil, for: s) }
            for c in s.characteristics ?? [] { chars[c.uuid] = c }
        }
        for u in [WM.status, WM.updCtrl] {
            if let c = chars[u] {
                let _: Bool = try await wait("notify", timeout: 10) { p.setNotifyValue(true, for: c) }
            }
        }
        connectedName = dev.name
    }

    func disconnect() {
        if let p = current { central.cancelPeripheralConnection(p) }
        current = nil
        connectedName = nil
        chars.removeAll()
        failAll(BLEError.disconnected)
    }

    var isConnected: Bool { current?.state == .connected }
    func supports(_ uuid: CBUUID) -> Bool { chars[uuid] != nil }

    // MARK: 读写

    private func char(_ u: CBUUID) throws -> CBCharacteristic {
        guard isConnected else { throw BLEError.disconnected }
        guard let c = chars[u] else { throw BLEError.missing(u.uuidString.prefix(13).description) }
        return c
    }

    func readText(_ u: CBUUID) async throws -> String {
        let c = try char(u)
        let d: Data = try await wait("read-\(u)", timeout: 10) { current?.readValue(for: c) }
        return String(decoding: d, as: UTF8.self)
    }

    func write(_ u: CBUUID, _ text: String) async throws {
        try await write(u, Data(text.utf8))
    }

    func write(_ u: CBUUID, _ data: Data) async throws {
        let c = try char(u)
        let _: Bool = try await wait("write-\(u)", timeout: 10) {
            current?.writeValue(data, for: c, type: .withResponse)
        }
    }

    /// 无回应写（升级数据）：发送缓冲满了就等 peripheralIsReady
    func writeFast(_ u: CBUUID, _ data: Data) async throws {
        let c = try char(u)
        guard let p = current else { throw BLEError.disconnected }
        while !p.canSendWriteWithoutResponse {
            await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in writeReadyWaiter = k }
            guard isConnected else { throw BLEError.disconnected }
        }
        p.writeValue(data, for: c, type: .withoutResponse)
    }

    var maxFastWrite: Int {
        current?.maximumWriteValueLength(for: .withoutResponse) ?? 20
    }

    func clearLines() { lines.removeAll() }

    /// 下一条通知（主程序 STATUS 或恢复程序 CTRL）
    func nextLine(timeout: TimeInterval) async throws -> String {
        if !lines.isEmpty { return lines.removeFirst() }
        return try await wait("line", timeout: timeout) {}
    }

    private func pushLine(_ s: String) {
        if waiters["line"] != nil { finish("line", .success(s)) } else { lines.append(s) }
    }
}

// MARK: - 代理（CoreBluetooth 在主队列回调；转到主 actor 上处理）

private func onMain(_ f: @escaping @MainActor () -> Void) {
    if #available(iOS 17.0, *), Thread.isMainThread {
        MainActor.assumeIsolated { f() }
    } else {
        Task { @MainActor in f() }
    }
}

extension BLEClient: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ c: CBCentralManager) {
        let on = c.state == .poweredOn
        onMain {
            self.powered = on
            if on { self.startScan() } else { self.failAll(BLEError.off) }
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                                    advertisementData ad: [String: Any], rssi: NSNumber) {
        let uuids = (ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let advName = ad[CBAdvertisementDataLocalNameKey] as? String
        let isSettings = uuids.contains(WM.settingsService)
        let upd = uuids.contains(WM.upgradeService) || (!isSettings && (advName ?? p.name ?? "").hasSuffix("-UPD"))
        var rawName = advName ?? p.name ?? "WeMate"
        if isSettings && rawName.hasSuffix("-UPD") {
            rawName = String(rawName.dropLast(4))
        }
        let name = rawName
        let id = p.identifier
        let r = rssi.intValue
        onMain {
            self.peripherals[id] = p
            let dev = FoundDevice(id: id, name: name, rssi: r, isUpgradeMode: upd, lastSeen: Date())
            if let i = self.found.firstIndex(where: { $0.id == id }) {
                // 名字从扫描回应里来，第一次可能只拿到广播包：有名字了再覆盖
                var d = dev
                if name == "WeMate" {
                    let prev = self.found[i].name
                    d.name = (!upd && prev.hasSuffix("-UPD")) ? String(prev.dropLast(4)) : prev
                }
                self.found[i] = d
            } else {
                self.found.append(dev)
            }
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        onMain { self.finish("connect", .success(true)) }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        onMain { self.finish("connect", .failure(error ?? BLEError.disconnected)) }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        let id = p.identifier
        onMain {
            guard self.current?.identifier == id else { return }
            self.current = nil
            self.connectedName = nil
            self.failAll(BLEError.disconnected)
            self.startScan()
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        onMain { self.finish("services", error.map { .failure($0) } ?? .success(true)) }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        onMain { self.finish("chars", error.map { .failure($0) } ?? .success(true)) }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        onMain { self.finish("notify", error.map { .failure($0) } ?? .success(true)) }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        let u = c.uuid
        let v = c.value ?? Data()
        onMain {
            if u == WM.status || u == WM.updCtrl {
                if error == nil { self.pushLine(String(decoding: v, as: UTF8.self)) }
            } else if let e = error {
                self.finish("read-\(u)", .failure(Self.attError(e)))
            } else {
                self.finish("read-\(u)", .success(v))
            }
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        let u = c.uuid
        onMain { self.finish("write-\(u)", error.map { .failure(Self.attError($0)) } ?? .success(true)) }
    }

    nonisolated func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) {
        onMain {
            self.writeReadyWaiter?.resume()
            self.writeReadyWaiter = nil
        }
    }

    /// ATT 错误换成人话（固件没认证时回 0x08 未授权）
    nonisolated static func attError(_ e: Error) -> Error {
        let ns = e as NSError
        if ns.domain == CBATTErrorDomain, ns.code == CBATTError.insufficientAuthorization.rawValue {
            return BLEError.device("还没认证，请重新连接配对")
        }
        if ns.domain == CBATTErrorDomain, ns.code == CBATTError.invalidAttributeValueLength.rawValue {
            return BLEError.device("内容太长")
        }
        return e
    }
}
