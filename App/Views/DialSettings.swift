import SwiftUI

struct DialSettings: View {
    @Binding var values: [String: String]
    @State private var showRotation = false

    private static let variants = [
        1: ["无", "蓝圈", "指南针", "蓝圈 + 指南针"],
        3: ["无", "蓝圈", "指南针", "蓝圈 + 指南针"],
        4: ["无", "蓝圈", "指南针", "蓝圈 + 指南针"],
        5: ["卡片", "彩色卡片", "电池条"],
        9: ["卡片", "彩色卡片", "电池条"],
        7: ["烈焰", "弹射"],
    ]
    private static let ringKeys = [1: "ringd", 3: "ringc", 4: "ringp"]
    private static let batteryShifts = [5: 0, 9: 4, 7: 8]
    private static let variantBits = [1: 10, 3: 14, 4: 18, 5: 22, 9: 25, 7: 28]

    private var current: Int { Int(values["dial"] ?? "") ?? 0 }
    private var source: String { values["src"] ?? "0" }
    private var availableDials: [Opt] {
        SettingsSpec.dials.filter { Self.available(Int($0.v) ?? 0, source: source) }
    }

    private var dialIds: [Int] {
        var ids = availableDials.compactMap { Int($0.v) }
        if !ids.contains(current) { ids.insert(current, at: 0) }
        return ids
    }

    private func dialTitle(_ id: Int) -> String {
        SettingsSpec.dials.first { Int($0.v) == id }?.t ?? "当前表盘（编号 \(id)）"
    }

    private func selectDial(_ next: Int) {
        var updated = values
        updated["dial"] = String(next)
        if updated["home"] != nil {
            updated["home"] = String(next)
        }
        Self.adjustForSource(&updated)
        values = updated
    }

    var body: some View {
        Section {
            let ids = dialIds
            let curIndex = ids.firstIndex(of: current) ?? 0
            VStack(spacing: 10) {
                TabView(selection: Binding(
                    get: { current },
                    set: { selectDial($0) }
                )) {
                    ForEach(ids, id: \.self) { id in
                        VStack(spacing: 10) {
                            Image("dial_\(id)")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 188, height: 188)
                                .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                            Text(dialTitle(id))
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .tag(id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: 236)

                HStack(spacing: 12) {
                    Button {
                        guard curIndex > 0 else { return }
                        withAnimation(.easeInOut(duration: 0.2)) { selectDial(ids[curIndex - 1]) }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .disabled(curIndex <= 0)
                    .opacity(curIndex > 0 ? 1 : 0.25)

                    HStack(spacing: 5) {
                        ForEach(Array(ids.enumerated()), id: \.offset) { idx, id in
                            Capsule()
                                .fill(idx == curIndex ? Color.accentColor : Color.secondary.opacity(0.35))
                                .frame(width: idx == curIndex ? 16 : 6, height: 6)
                                .onTapGesture {
                                    withAnimation(.easeInOut(duration: 0.2)) { selectDial(id) }
                                }
                        }
                    }
                    .frame(maxWidth: .infinity)

                    Button {
                        guard curIndex + 1 < ids.count else { return }
                        withAnimation(.easeInOut(duration: 0.2)) { selectDial(ids[curIndex + 1]) }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.body.weight(.semibold))
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .disabled(curIndex + 1 >= ids.count)
                    .opacity(curIndex + 1 < ids.count ? 1 : 0.25)
                }

                Text("左右滑动切换 · \(curIndex + 1) / \(ids.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
            let options = Self.allowedVariants(current, source: source)
            if Self.hasVariantSettings(current, in: values), options.count > 1 {
                Picker("表盘样式", selection: Binding(
                    get: { Self.variant(current, in: values) },
                    set: { next in
                        var updated = values
                        Self.setVariant(next, for: current, in: &updated)
                        values = updated
                    }
                )) {
                    ForEach(options, id: \.self) { index in
                        Text(Self.variants[current]?[index] ?? "").tag(index)
                    }
                    if !options.contains(Self.variant(current, in: values)) {
                        Text("当前配置").tag(Self.variant(current, in: values))
                    }
                }
            }
            if source != "0", (0...10).contains(current), values["bsmm"] != nil {
                Toggle("此表盘显示盲区提醒", isOn: flag("bsmm", bit: current))
            }
            if values["dialen"] != nil {
                Button("参与切换的表盘（滚轮与按键共用）") { showRotation = true }
                    .sheet(isPresented: $showRotation) {
                        NavigationStack {
                            Form {
                                ForEach(availableDials, id: \.v) { dial in
                                    rotationRows(dial)
                                }
                                Section {
                                    Button("勾选所有可用组合") { selectAll() }
                                } footer: {
                                    Text("未勾选的表盘与样式，方向盘滚轮和仪表按键切换均跳过。")
                                }
                            }
                            .navigationTitle("参与切换的表盘")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("完成") { showRotation = false }
                                }
                            }
                        }
                    }
            }
        } header: {
            Label("表盘", systemImage: "gauge.with.dots.needle.67percent")
        }
    }

    private func rotationRows(_ dial: Opt) -> some View {
        let id = Int(dial.v) ?? 0
        let enabled = flag("dialen", bit: Self.dialBit(id), required: id == current)
        return Section {
            Toggle(dial.t, isOn: enabled).disabled(id == current)
            if enabled.wrappedValue, let firstBit = Self.variantBits[id], let names = Self.variants[id] {
                ForEach(Self.allowedVariants(id, source: source), id: \.self) { option in
                    let active = id == current && option == Self.variant(id, in: values)
                    Toggle(names[option], isOn: flag("dialen", bit: firstBit + option, required: active))
                        .disabled(active)
                        .padding(.leading, 12)
                }
            }
        }
    }

    private func flag(_ key: String, bit: Int, required: Bool = false) -> Binding<Bool> {
        Binding(
            get: { required || Self.mask(key, in: values) & (1 << bit) != 0 },
            set: { enabled in
                var updated = values
                Self.setBit(bit, enabled || required, for: key, in: &updated)
                values = updated
            }
        )
    }

    private func selectAll() {
        var updated = values
        for dial in availableDials {
            guard let id = Int(dial.v) else { continue }
            Self.setBit(Self.dialBit(id), true, for: "dialen", in: &updated)
            if let first = Self.variantBits[id] {
                for index in Self.allowedVariants(id, source: source) {
                    Self.setBit(first + index, true, for: "dialen", in: &updated)
                }
            }
        }
        values = updated
    }

    static func adjustForSource(_ values: inout [String: String]) {
        guard var dial = Int(values["dial"] ?? "") else { return }
        let source = values["src"] ?? "0"
        if !available(dial, source: source) {
            dial = 0
            values["dial"] = "0"
            if values["home"] != nil { values["home"] = "0" }
        }
        let options = allowedVariants(dial, source: source)
        let saved = variant(dial, in: values)
        if hasVariantSettings(dial, in: values), let first = options.first, !options.contains(saved) {
            setVariant(dial == 1 || dial == 3 || dial == 4 ? saved & 1 : first, for: dial, in: &values)
        }
    }

    static func includeCurrentInRotation(_ values: inout [String: String]) {
        guard let dial = Int(values["dial"] ?? ""), (0...11).contains(dial), values["dialen"] != nil else { return }
        setBit(dialBit(dial), true, for: "dialen", in: &values)
        if let first = variantBits[dial] {
            let index = variant(dial, in: values)
            if allowedVariants(dial, source: values["src"] ?? "0").contains(index) {
                setBit(first + index, true, for: "dialen", in: &values)
            }
        }
    }

    private static func available(_ dial: Int, source: String) -> Bool {
        switch dial {
        case 5, 7: return source != "0"
        case 6, 9: return source == "1"
        default: return true
        }
    }

    private static func allowedVariants(_ dial: Int, source: String) -> [Int] {
        guard available(dial, source: source), let names = variants[dial] else { return [] }
        if ringKeys[dial] != nil, source == "0" { return [0, 1] }
        if dial == 5, source == "2" { return [0] }
        return Array(names.indices)
    }

    private static func hasVariantSettings(_ dial: Int, in values: [String: String]) -> Bool {
        if let key = ringKeys[dial] { return values[key] != nil && values["cmpm"] != nil }
        return batteryShifts[dial] != nil && values["bpst"] != nil
    }

    private static func variant(_ dial: Int, in values: [String: String]) -> Int {
        if let key = ringKeys[dial] {
            let ring = values[key] == "1" ? 1 : 0
            let compass = (mask("cmpm", in: values) >> dial) & 1
            return ring + Int(compass) * 2
        }
        if let shift = batteryShifts[dial] { return Int((mask("bpst", in: values) >> shift) & 15) }
        return 0
    }

    private static func setVariant(_ index: Int, for dial: Int, in values: inout [String: String]) {
        if let key = ringKeys[dial] {
            values[key] = index & 1 == 1 ? "1" : "0"
            setBit(dial, index & 2 != 0, for: "cmpm", in: &values)
        } else if let shift = batteryShifts[dial] {
            let saved = mask("bpst", in: values)
            values["bpst"] = String((saved & ~(UInt32(15) << shift)) | (UInt32(index) << shift))
        }
    }

    private static func dialBit(_ dial: Int) -> Int { dial >= 10 ? dial + 20 : dial }

    private static func mask(_ key: String, in values: [String: String]) -> UInt32 {
        UInt32(values[key] ?? "") ?? 0
    }

    private static func setBit(_ bit: Int, _ enabled: Bool, for key: String, in values: inout [String: String]) {
        let flag = UInt32(1) << bit
        let saved = mask(key, in: values)
        values[key] = String(enabled ? saved | flag : saved & ~flag)
    }
}
