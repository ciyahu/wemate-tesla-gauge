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

    static let groups: [FieldGroup] = [
        FieldGroup(title: "屏幕与亮度", icon: "sun.max", fields: [
            Field(key: "rot", title: "屏幕方向", kind: .seg([Opt(v: "0", t: "0°"), Opt(v: "90", t: "90°"),
                                                          Opt(v: "180", t: "180°"), Opt(v: "270", t: "270°")])),
            Field(key: "bl", title: "固定亮度", kind: .slider(min: 10, max: 100, step: 5, unit: "%")),
        ]),
        FieldGroup(title: "数据来源与连接", icon: "antenna.radiowaves.left.and.right", fields: [
            Field(key: "src", title: "数据来源", note: "非凡/TITA 不连车、不刷卡；副表模式下这一项不起作用",
                  kind: .seg([Opt(v: "0", t: "原厂直连"), Opt(v: "1", t: "非凡模块"), Opt(v: "2", t: "TITA")])),
            Field(key: "extpwd", title: "非凡密码", note: "4 位，默认 1234",
                  kind: .text(max: 4, placeholder: "1234", upper: false),
                  visible: { $0["src"] == "1" }),
            Field(key: "sportauto", title: "自动切换运动表盘",
                  note: "运动模式持续 0.5 秒后切入，关闭满 1 秒后返回。手动选择的运动表盘不受影响。",
                  kind: .toggle, visible: { notTesla($0) && $0["role"] != "2" }),
            Field(key: "bsmdim", title: "盲区提醒时速度调暗到",
                  kind: .seg([Opt(v: "40", t: "40%"), Opt(v: "60", t: "60%"), Opt(v: "80", t: "80%"), Opt(v: "0", t: "不调暗")]),
                  visible: { notTesla($0) && Int($0["bsmm"] ?? "1") != 0 }),
        ]),
        FieldGroup(title: "车辆与主副表", icon: "car", fields: [
            Field(key: "vin", title: "车辆识别码 VIN", note: "改 VIN 要重新在车上刷卡配对；主副表也靠 VIN 配对",
                  kind: .text(max: 17, placeholder: "17 位", upper: true)),
            Field(key: "role", title: "主副表模式", note: "主副表填相同 VIN 自动匹配；副表只接收主表，不连车、不刷卡",
                  kind: .seg([Opt(v: "0", t: "独立"), Opt(v: "1", t: "主表"), Opt(v: "2", t: "副表")])),
        ]),
        FieldGroup(title: "高级与调试", icon: "wrench.and.screwdriver", fields: [
            Field(key: "fpsov", title: "显示数据帧率", note: "表盘底部显示 dps / avg / fps", kind: .toggle),
            Field(key: "wpcdbg", title: "无线调试", note: "表盘顶部显示无线供电读数", kind: .toggle),
            Field(key: "demoboot", title: "开机自动演示", kind: .toggle),
        ]),
    ]

    static let editableKeys = Set(groups.flatMap(\.fields).map(\.key)).union([
        "dial", "dialen", "ringd", "ringc", "ringp", "cmpm", "bpst", "bsmm",
        "blmode", "sched", "extdev1", "extdev2",
    ])
}

struct SettingsView: View {
    @EnvironmentObject var session: DeviceSession
    @State private var draft: [String: String] = [:]
    @State private var schedule: [BrightnessSlot] = []
    @State private var display: DisplayRules?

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
                InfoRow(title: "主程序", value: session.firmwareVersion.isEmpty ? "未检测到" : session.firmwareVersion)
                InfoRow(title: "恢复程序", value: session.recoveryVersion.isEmpty ? "未检测到" : session.recoveryVersion)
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
                            Picker("自动亮度", selection: binding("blmode")) {
                                Text("关闭").tag("0")
                                Text("定时").tag("1")
                                if SettingsSpec.notTesla(draft) || draft["blmode"] == "2" {
                                    Text("跟随车机").tag("2")
                                }
                            }
                            if timedBrightness {
                                BrightnessScheduleRows(slots: $schedule)
                            }
                        }
                        if external { externalDevicePicker }
                    } header: {
                        Label(g.title, systemImage: g.icon)
                    }
                }
            }
            DisplaySettings(draft: $display)
            if let m = session.message {
                Section { Text(m).foregroundStyle(.secondary) }
            }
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
