import SwiftUI

/// 设置项：字段名、取值和网页设置页（固件 tita_setup_ap.c）一一对应
struct Opt: Hashable { let v: String; let t: String }

enum FieldKind {
    case seg([Opt])
    case menu([Opt])
    case toggle
    case slider(min: Double, max: Double, step: Double, unit: String)
    case text(max: Int, placeholder: String, upper: Bool, digits: Bool)
}

struct Field: Identifiable {
    let key: String
    let title: String
    var note: String? = nil
    let kind: FieldKind
    /// 这项在当前草稿下要不要显示（比如密码只有非凡/TITA 才有）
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
        Opt(v: "3", t: "纯时间"), Opt(v: "6", t: "胎压（非凡）"), Opt(v: "2", t: "全模拟"),
        Opt(v: "5", t: "充电表盘（非凡/TITA）"), Opt(v: "9", t: "电池信息（非凡）"), Opt(v: "7", t: "零百（非凡/TITA）"),
        Opt(v: "10", t: "运动"), Opt(v: "11", t: "音乐频谱"),
    ]
    static let dbm: [Opt] = [-24, -21, -18, -15, -12, -9, -6, -3, 0, 3, 6, 9, 12, 15, 18, 20]
        .map { Opt(v: "\($0)", t: "\($0 > 0 ? "+" : "")\($0) dBm") }
    static let notTesla: ([String: String]) -> Bool = { ($0["src"] ?? "0") != "0" }

    static let groups: [FieldGroup] = [
        FieldGroup(title: "表盘", icon: "gauge.with.dots.needle.67percent", fields: [
            Field(key: "dial", title: "表盘样式", note: "各表盘的配置、滚轮切换勾选暂时还在网页设置里改", kind: .menu(dials)),
        ]),
        FieldGroup(title: "屏幕与亮度", icon: "sun.max", fields: [
            Field(key: "rot", title: "屏幕方向", kind: .seg([Opt(v: "0", t: "0°"), Opt(v: "90", t: "90°"),
                                                          Opt(v: "180", t: "180°"), Opt(v: "270", t: "270°")])),
            Field(key: "bl", title: "固定亮度", kind: .slider(min: 10, max: 100, step: 5, unit: "%")),
            Field(key: "blmode", title: "自动亮度", note: "跟随车机只有非凡/TITA 能用；定时按车辆时间切换",
                  kind: .seg([Opt(v: "0", t: "关闭"), Opt(v: "1", t: "定时"), Opt(v: "2", t: "跟随车机")])),
            Field(key: "sched", title: "定时亮度", note: "格式 07:00=80,19:00=30（时间=亮度%，逗号分隔）",
                  kind: .text(max: 120, placeholder: "07:00=80,19:00=30", upper: false, digits: false),
                  visible: { $0["blmode"] == "1" }),
        ]),
        FieldGroup(title: "数据来源与连接", icon: "antenna.radiowaves.left.and.right", fields: [
            Field(key: "src", title: "数据来源", note: "非凡/TITA 不连车、不刷卡；副表模式下这一项不起作用",
                  kind: .seg([Opt(v: "0", t: "原厂直连"), Opt(v: "1", t: "非凡模块"), Opt(v: "2", t: "TITA")])),
            Field(key: "extpwd", title: "非凡密码", note: "4 位，默认 1234",
                  kind: .text(max: 4, placeholder: "1234", upper: false, digits: true), visible: notTesla),
            Field(key: "bsmdim", title: "盲区提醒时速度调暗到",
                  kind: .seg([Opt(v: "40", t: "40%"), Opt(v: "60", t: "60%"), Opt(v: "80", t: "80%"), Opt(v: "0", t: "关闭")]),
                  visible: notTesla),
        ]),
        FieldGroup(title: "车辆与主副表", icon: "car", fields: [
            Field(key: "vin", title: "车辆识别码 VIN", note: "改 VIN 要重新在车上刷卡配对；主副表也靠 VIN 配对",
                  kind: .text(max: 17, placeholder: "17 位", upper: true, digits: false)),
            Field(key: "role", title: "主副表模式", note: "主副表填相同 VIN 自动匹配；副表只接收主表，不连车、不刷卡",
                  kind: .seg([Opt(v: "0", t: "独立"), Opt(v: "1", t: "主表"), Opt(v: "2", t: "副表")])),
        ]),
        FieldGroup(title: "高级与调试", icon: "wrench.and.screwdriver", fields: [
            Field(key: "fpsov", title: "显示数据帧率", note: "表盘底部显示 dps / avg / fps", kind: .toggle),
            Field(key: "wpcdbg", title: "无线调试", note: "表盘顶部显示无线供电读数", kind: .toggle),
            Field(key: "demoboot", title: "开机自动演示", kind: .toggle),
            Field(key: "cpu", title: "CPU 频率",
                  kind: .seg([Opt(v: "80", t: "80 MHz"), Opt(v: "160", t: "160 MHz"), Opt(v: "240", t: "240 MHz")])),
            Field(key: "dbm", title: "蓝牙发射功率", kind: .menu(dbm)),
        ]),
    ]
}

struct SettingsView: View {
    @EnvironmentObject var session: DeviceSession
    @State private var draft: [String: String] = [:]
    @State private var rules = ""
    @State private var showRules = false

    private var changes: [(String, String)] {
        draft.keys.sorted().compactMap { k in
            let v = draft[k] ?? ""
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
                InfoRow(title: "固件版本", value: session.firmwareVersion)
            }
            ForEach(SettingsSpec.groups) { g in
                let fields = g.fields.filter { session.config[$0.key] != nil && $0.visible(draft) }
                if !fields.isEmpty {
                    Section {
                        ForEach(fields) { f in FieldRow(field: f, value: binding(f.key)) }
                    } header: {
                        Label(g.title, systemImage: g.icon)
                    }
                }
            }
            Section {
                DisclosureGroup("显示规则（高级）", isExpanded: $showRules) {
                    TextEditor(text: $rules)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 90)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("保存显示规则") { Task { await session.saveDisplayRules(rules) } }
                        .disabled(rules == session.displayRules || session.busy)
                }
            } footer: {
                Text("显示规则是网页设置里的 display 字段原文（开机扫表、快速上电、速度数字颜色等）。不清楚就别改。")
            }
            if let m = session.message {
                Section { Text(m).foregroundStyle(.secondary) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                Task { await session.save(changes: changes) }
            } label: {
                HStack {
                    if session.busy { ProgressView().tint(.white) }
                    Text(changes.isEmpty ? "没有改动" : "保存 \(changes.count) 项改动")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled(changes.isEmpty || session.busy)
            .padding()
            .background(.ultraThinMaterial)
        }
        .onAppear { reload() }
        .onChange(of: session.config) { _ in reload() }
        .onChange(of: session.displayRules) { v in rules = v }
        .refreshable {
            do { try await session.loadSettings() } catch { session.message = error.localizedDescription }
        }
    }

    private func reload() {
        draft = session.config
        rules = session.displayRules
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { draft[key] ?? "" }, set: { draft[key] = $0 })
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
            case .menu(let opts):
                Picker(field.title, selection: $value) {
                    ForEach(opts, id: \.self) { Text($0.t).tag($0.v) }
                    if !opts.contains(where: { $0.v == value }) { Text(value).tag(value) }
                }
            case let .slider(lo, hi, step, unit):
                HStack {
                    Text(field.title)
                    Spacer()
                    Text("\(value)\(unit)").foregroundStyle(.secondary).monospacedDigit()
                }
                Slider(value: Binding(get: { Double(value) ?? lo },
                                      set: { value = String(Int(($0 / step).rounded() * step)) }),
                       in: lo...hi, step: step)
            case let .text(maxLen, placeholder, upper, digits):
                HStack {
                    Text(field.title)
                    Spacer(minLength: 12)
                    TextField(placeholder, text: Binding(get: { value }, set: { v in
                        var s = upper ? v.uppercased() : v
                        if digits { s = s.filter(\.isNumber) }
                        value = String(s.prefix(maxLen))
                    }))
                    .multilineTextAlignment(.trailing)
                    .keyboardType(digits ? .numberPad : .asciiCapable)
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
