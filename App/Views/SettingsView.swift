import SwiftUI

/// 设置项：字段名、取值和网页设置页（固件 tita_setup_ap.c）一一对应
struct Opt: Hashable { let v: String; let t: String }

enum FieldKind {
    case seg([Opt])
    case toggle
    case slider(min: Double, max: Double, step: Double, unit: String)
    case text(max: Int, placeholder: String, upper: Bool)
}

struct Field: Identifiable {
    let key: String
    let title: String
    var note: String? = nil
    let kind: FieldKind
    /// 这项在当前草稿下要不要显示（比如只有非凡使用密码）
    var visible: ([String: String]) -> Bool = { _ in true }
    var id: String { key }
}

struct FieldGroup: Identifiable {
    let title: String
    let icon: String
    let fields: [Field]
    var id: String { title }
}

enum SettingsSpec {
    /// 固件里表盘编号和名称；顺序是滚轮、设置页里的顺序
    static let dials: [Opt] = [
        Opt(v: "1", t: "纯数字"), Opt(v: "0", t: "复合"), Opt(v: "4", t: "纯功率"), Opt(v: "8", t: "机械表"),
        Opt(v: "3", t: "纯时间"), Opt(v: "6", t: "胎压（非凡）"), Opt(v: "2", t: "Audi"),
        Opt(v: "5", t: "充电表盘（非凡/TITA）"), Opt(v: "9", t: "电池信息（非凡）"), Opt(v: "7", t: "零百（非凡/TITA）"),
        Opt(v: "10", t: "运动"), Opt(v: "11", t: "音乐频谱"),
    ]
    static let notTesla: ([String: String]) -> Bool = { ($0["src"] ?? "0") != "0" }

    static let volumes: [Opt] = [
        Opt(v: "0", t: "关"), Opt(v: "1", t: "1 档"), Opt(v: "2", t: "2 档"),
        Opt(v: "3", t: "3 档"), Opt(v: "4", t: "4 档"), Opt(v: "5", t: "5 档"),
    ]
    static let temps: [Opt] = [
        Opt(v: "-5", t: "暖 5"), Opt(v: "-4", t: "暖 4"), Opt(v: "-3", t: "暖 3"),
        Opt(v: "-2", t: "暖 2"), Opt(v: "-1", t: "暖 1"), Opt(v: "0", t: "标准"),
        Opt(v: "1", t: "冷 1"), Opt(v: "2", t: "冷 2"), Opt(v: "3", t: "冷 3"),
        Opt(v: "4", t: "冷 4"), Opt(v: "5", t: "冷 5"),
    ]

    static let groups: [FieldGroup] = [
        FieldGroup(title: "车辆与连接", icon: "car", fields: [
            Field(key: "src", title: "数据来源", note: "非凡/TITA 不连车、不刷卡；副表模式下这一项不起作用",
                  kind: .seg([Opt(v: "0", t: "原厂蓝牙"), Opt(v: "1", t: "非凡模块"), Opt(v: "2", t: "TITA")])),
            Field(key: "role", title: "主副表模式", note: "主副表填相同 VIN 自动匹配；副表只接收主表，不连车、不刷卡",
                  kind: .seg([Opt(v: "0", t: "独立"), Opt(v: "1", t: "主表"), Opt(v: "2", t: "副表")])),
            Field(key: "vin", title: "车辆 VIN", note: "改 VIN 要重新在车上刷卡配对；主副表也靠 VIN 配对",
                  kind: .text(max: 17, placeholder: "17 位", upper: true)),
            Field(key: "extpwd", title: "非凡密码", note: "4 位，默认 1234",
                  kind: .text(max: 4, placeholder: "1234", upper: false),
                  visible: { $0["src"] == "1" }),
        ]),
        FieldGroup(title: "屏幕与声音", icon: "sun.max", fields: [
            Field(key: "rot", title: "屏幕方向", kind: .seg([Opt(v: "0", t: "0°"), Opt(v: "90", t: "90°"),
                                                          Opt(v: "180", t: "180°"), Opt(v: "270", t: "270°")])),
            Field(key: "bl", title: "固定亮度", kind: .slider(min: 10, max: 100, step: 5, unit: "%")),
            Field(key: "sportauto", title: "自动切换运动表盘",
                  note: "运动模式持续 0.5 秒后切入，关闭满 1 秒后返回。手动选择的运动表盘不受影响。",
                  kind: .toggle, visible: { notTesla($0) && $0["role"] != "2" }),
            Field(key: "bsmdim", title: "盲区提醒调暗",
                  kind: .seg([Opt(v: "40", t: "40%"), Opt(v: "60", t: "60%"), Opt(v: "80", t: "80%"), Opt(v: "0", t: "不调暗")]),
                  visible: { notTesla($0) && Int($0["bsmm"] ?? "1") != 0 }),
            Field(key: "stat", title: "行车统计", kind: .toggle),
        ]),
    ]

    static let advancedFields: [Field] = [
        Field(key: "fpsov", title: "表盘调试信息", note: "同开同关：底部帧率与顶部无线供电读数", kind: .toggle),
        Field(key: "log", title: "日志及行车记录", note: "排查问题时开启，平时保持关闭", kind: .toggle),
        Field(key: "demoboot", title: "开机自动演示", kind: .toggle),
        Field(key: "diagboot", title: "开机进入诊断页", note: "产测与硬件排障用，平时保持关闭", kind: .toggle),
    ]

    static let editableKeys = Set(groups.flatMap(\.fields).map(\.key))
        .union(advancedFields.map(\.key))
        .union([
            "dial", "home", "dialen", "ringd", "ringc", "ringp", "cmpm", "bpst", "bsmm",
            "blmode", "sched", "extdev1", "extdev2", "bootvol", "keyvol", "temp",
        ])
}

struct SettingsView: View {
    @EnvironmentObject var session: DeviceSession
    @State private var draft: [String: String] = [:]
    @State private var schedule: [BrightnessSlot] = []
    @State private var display: DisplayRules?
    @State private var showAdvanced = false
    @State private var confirmWifi = false
    @State private var confirmZbClear = false
    @State private var confirmCarPair = false

    private var externalKey: String { "extdev\(draft["src"] ?? "0")" }
    private var timedBrightness: Bool { draft["blmode"] == "1" && draft["sched"] != nil }
    private var scheduleValid: Bool {
        !timedBrightness || Set(schedule.map(\.minute)).count == schedule.count
    }
    private var displayChange: String? {
        guard let text = display?.encoded, text != DisplayRules(session.displayRules)?.encoded else { return nil }
        return text
    }
    private var canSave: Bool {
        scheduleValid && (display == nil || display?.encoded != nil) && !session.busy
    }

    private var changes: [(String, String)] {
        var values = draft
        if timedBrightness {
            values["sched"] = BrightnessSlot.encode(schedule)
        }
        if values.contains(where: { $0.value != session.config[$0.key] }) {
            DialSettings.includeCurrentInRotation(&values)
        }
        return values.keys.sorted().compactMap { k in
            let v = values[k] ?? ""
            return v != (session.config[k] ?? "") ? (k, v) : nil
        }
    }

    var body: some View {
        Form {
            if session.needsReboot {
                Section {
                    HStack {
                        Text("部分设置重启后生效").font(.subheadline)
                        Spacer()
                        Button("立即重启") { Task { await session.reboot() } }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            Section {
                InfoRow(title: "硬件版本", value: session.hardwareVersion)
                InfoRow(title: "UID", value: session.uid)
                InfoRow(title: "固件", value: session.firmwareVersion.isEmpty ? "未检测到" : session.firmwareVersion)
                InfoRow(title: "Boot", value: session.recoveryVersion.isEmpty ? "未检测到" : session.recoveryVersion)
            }
            if draft["dial"] != nil {
                DialSettings(values: $draft)
            }
            ForEach(SettingsSpec.groups) { g in
                let fields = g.fields.filter { session.config[$0.key] != nil && $0.visible(draft) }
                let brightness = fields.contains { $0.key == "bl" } && draft["blmode"] != nil
                let external = fields.contains { $0.key == "src" } && SettingsSpec.notTesla(draft)
                if !fields.isEmpty || brightness || external {
                    Section {
                        ForEach(fields) { f in FieldRow(field: f, value: binding(f.key)) }
                        if brightness {
                            Picker("亮度模式", selection: binding("blmode")) {
                                Text("固定").tag("0")
                                Text("定时").tag("1")
                                if SettingsSpec.notTesla(draft) || draft["blmode"] == "2" {
                                    Text("跟随车机").tag("2")
                                }
                            }
                            if timedBrightness {
                                BrightnessScheduleRows(slots: $schedule)
                            }
                            if session.config["bootvol"] != nil {
                                Picker("开机提示音", selection: binding("bootvol")) {
                                    ForEach(SettingsSpec.volumes, id: \.v) { Text($0.t).tag($0.v) }
                                }
                            }
                            if session.config["keyvol"] != nil {
                                Picker("按键提示音", selection: binding("keyvol")) {
                                    ForEach(SettingsSpec.volumes, id: \.v) { Text($0.t).tag($0.v) }
                                }
                            }
                            Button("清空零百纪录", role: .destructive) { confirmZbClear = true }
                        }
                        if external { externalDevicePicker }
                        if fields.contains(where: { $0.key == "src" }) && session.isExt33 {
                            if session.isCarPaired {
                                Text("车机蓝牙辅助：已配对（自动辅助获取时间，与原厂蓝牙直连共用配对信息）")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("当前为 33 字节原厂非凡模块。可授权车机蓝牙辅助获取时间等车况（仅读数据，不作为车钥匙解锁，与原厂蓝牙直连共用配对信息）。")
                                    .font(.caption).foregroundStyle(.secondary)
                                Button("使用车机蓝牙辅助获取信息") { confirmCarPair = true }
                            }
                        }
                    } header: {
                        Label(g.title, systemImage: g.icon)
                    }
                }
            }
            DisplaySettings(draft: $display)
            Section {
                DisclosureGroup("高级与调试", isExpanded: $showAdvanced) {
                    ForEach(SettingsSpec.advancedFields.filter { session.config[$0.key] != nil }) { f in
                        FieldRow(field: f, value: binding(f.key))
                    }
                    if session.config["temp"] != nil {
                        Picker("色温", selection: binding("temp")) {
                            ForEach(SettingsSpec.temps, id: \.v) { Text($0.t).tag($0.v) }
                        }
                    }
                    Button("进入硬件检测（仅本次，不改开机开关）") {
                        Task { await session.enterDiagnostics() }
                    }
                    Button("开启 WiFi 设置") { confirmWifi = true }
                }
            }
            if let m = session.message {
                Section { Text(m).foregroundStyle(.secondary) }
            }
        }
        .confirmationDialog("开启 WiFi 设置？", isPresented: $confirmWifi, titleVisibility: .visible) {
            Button("开启 WiFi 设置") { Task { await session.enterWifiSetup() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仪表将重启并开启 WiFi 热点（WeMate-Setup），蓝牙会暂时断开。")
        }
        .confirmationDialog("清空零百纪录？", isPresented: $confirmZbClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) { Task { await session.clearZeroToHundred() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清除仪表上保存的零百最好成绩。")
        }
        .confirmationDialog("车机蓝牙辅助配对", isPresented: $confirmCarPair, titleVisibility: .visible) {
            Button("开始配对") { Task { await session.startCarPair() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将连接车机蓝牙并触发刷卡配对（仅用于辅助获取时间等车况，不会解锁车辆），配对信息与原厂蓝牙直连共用。\n\n请准备好车辆钥匙卡，在车机中控弹窗提示时刷卡。继续？")
        }
        .disabled(session.busy)
        .safeAreaInset(edge: .bottom) {
            let pending = changes
            let rules = displayChange
            Button {
                Task { await session.save(changes: pending, display: rules) }
            } label: {
                HStack {
                    if session.busy { ProgressView().tint(.white) }
                    Text("保存设置")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled((pending.isEmpty && rules == nil) || !canSave)
            .padding()
            .background(.ultraThinMaterial)
        }
        .onAppear {
            reload()
            display = DisplayRules(session.displayRules)
        }
        .onChange(of: session.config) { _ in reload() }
        .onChange(of: session.displayRules) { display = DisplayRules($0) }
        .refreshable {
            guard !session.busy else { return }
            session.busy = true
            defer { session.busy = false }
            do { try await session.loadSettings() } catch { session.message = error.localizedDescription }
        }
    }

    private func reload() {
        draft = session.config.filter { SettingsSpec.editableKeys.contains($0.key) }
        schedule = BrightnessSlot.decode(draft["sched"] ?? "")
    }

    @ViewBuilder
    private var externalDevicePicker: some View {
        if let selected = draft[externalKey] {
            let devices = session.externalDevices.filter { $0.source == draft["src"] }
            Picker("外接设备", selection: binding(externalKey)) {
                Text("自动选择").tag("auto")
                if selected != "auto", !devices.contains(where: { $0.address == selected }) {
                    Text("已记住 · \(selected)").tag(selected)
                }
                ForEach(devices) { device in
                    Text(device.label).tag(device.address)
                }
            }
            Text("列表来自仪表上次运行时的蓝牙扫描。").font(.caption).foregroundStyle(.secondary)
        } else {
            Text(session.ble.supports(WM.externalDevices)
                 ? "设备列表暂未读到，可下拉刷新"
                 : "可在仪表的 Wi‑Fi 设置中选择外接设备")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { draft[key] ?? "" }, set: { value in
            var updated = draft
            let oldValue = updated[key]
            updated[key] = value
            if key == "src", value != oldValue {
                DialSettings.adjustForSource(&updated)
                if value == "0", updated["blmode"] == "2" {
                    updated["blmode"] = schedule.isEmpty ? "0" : "1"
                }
            }
            if key == "blmode", value == "1", value != oldValue, schedule.isEmpty, updated["sched"] != nil {
                schedule = BrightnessSlot.defaults
            }
            draft = updated
        })
    }
}

struct InfoRow: View {
    let title: String
    let value: String
    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(value.isEmpty ? "—" : value).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

struct FieldRow: View {
    let field: Field
    @Binding var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch field.kind {
            case .toggle:
                Toggle(field.title, isOn: Binding(get: { value == "1" }, set: { value = $0 ? "1" : "0" }))
            case .seg(let opts):
                Text(field.title)
                Picker(field.title, selection: $value) {
                    ForEach(opts, id: \.self) { Text($0.t).tag($0.v) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            case let .slider(lo, hi, step, unit):
                HStack {
                    Text(field.title)
                    Spacer()
                    Text("\(value)\(unit)").foregroundStyle(.secondary).monospacedDigit()
                }
                Slider(value: Binding(get: { Double(value) ?? lo },
                                      set: { value = String(Int(($0 / step).rounded() * step)) }),
                       in: lo...hi, step: step)
            case let .text(maxLen, placeholder, upper):
                HStack {
                    Text(field.title)
                    Spacer(minLength: 12)
                    TextField(placeholder, text: Binding(get: { value }, set: { v in
                        let text = upper ? v.uppercased() : v
                        let bytes = text.utf8.filter {
                            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                        }
                        value = String(decoding: bytes.prefix(maxLen), as: UTF8.self)
                    }))
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.asciiCapable)
                    .textInputAutocapitalization(upper ? .characters : .never)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
                }
            }
            if let n = field.note {
                Text(n).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
