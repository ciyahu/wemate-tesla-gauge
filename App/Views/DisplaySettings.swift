import SwiftUI
import UIKit

struct DisplayRules {
    struct Stop: Identifiable {
        let id = UUID()
        var threshold: String
        var color: UInt32
    }

    static let limit = 16
    var sweep: Bool
    var powerCycles: String
    var baseColor: UInt32
    var stops: [Stop]

    init?(_ text: String) {
        let groups = text.split(separator: ";", omittingEmptySubsequences: false)
        guard groups.count == 3, ["0", "1"].contains(groups[0]),
              ["0", "2", "3"].contains(groups[1]) else { return nil }
        let colors = groups[2].split(separator: ",", omittingEmptySubsequences: false)
        guard let first = colors.first, let base = Self.parseColor(first), colors.count <= Self.limit + 1 else {
            return nil
        }
        sweep = groups[0] == "1"
        powerCycles = String(groups[1])
        baseColor = base
        stops = []
        for value in colors.dropFirst() {
            let pair = value.split(separator: "=", omittingEmptySubsequences: false)
            guard pair.count == 2, let threshold = Self.threshold(String(pair[0])),
                  let color = Self.parseColor(pair[1]) else { return nil }
            stops.append(Stop(threshold: String(threshold), color: color))
        }
        guard encoded != nil else { return nil }
        stops.sort { (Int($0.threshold) ?? 0) < (Int($1.threshold) ?? 0) }
    }

    var encoded: String? {
        var bands: [Int: UInt32] = [:]
        guard stops.count <= Self.limit else { return nil }
        for stop in stops {
            guard let threshold = Self.threshold(stop.threshold), bands[threshold] == nil else { return nil }
            bands[threshold] = stop.color
        }
        let suffix = bands.sorted { $0.key < $1.key }.map {
            ",\($0.key)=\(String(format: "%06X", $0.value))"
        }.joined()
        return "\(sweep ? 1 : 0);\(powerCycles);\(String(format: "%06X", baseColor))\(suffix)"
    }

    private static func threshold(_ text: String) -> Int? {
        guard text.utf8.allSatisfy({ (48...57).contains($0) }),
              let value = Int(text), (0...998).contains(value) else { return nil }
        return value
    }

    private static func parseColor(_ text: Substring) -> UInt32? {
        guard text.utf8.count == 6, text.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else { return nil }
        return UInt32(text, radix: 16)
    }
}

struct DisplaySettings: View {
    @Binding var draft: DisplayRules?

    var body: some View {
        Group {
            if let rules = Binding($draft) {
                Section {
                    Toggle("开机扫表", isOn: rules.sweep)
                    Picker("快速通断电进入 Wi‑Fi 设置", selection: rules.powerCycles) {
                        Text("关闭").tag("0")
                        Text("连续 2 次").tag("2")
                        Text("连续 3 次").tag("3")
                    }
                } header: {
                    Label("显示与开机", systemImage: "display")
                }
                Section {
                    ColorPicker("默认颜色", selection: color(rules.baseColor), supportsOpacity: false)
                    ForEach(rules.stops) { $stop in
                        VStack(spacing: 8) {
                            HStack {
                                Text("车速超过")
                                Spacer()
                                TextField("0–998", text: Binding(
                                    get: { stop.threshold },
                                    set: { stop.threshold = String($0.filter { $0.isASCII && $0.isNumber }.prefix(3)) }
                                ))
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .accessibilityLabel("变色阈值")
                                Text("km/h").foregroundStyle(.secondary)
                            }
                            ColorPicker("速度数字颜色", selection: color($stop.color), supportsOpacity: false)
                            Button("移除此阈值", role: .destructive) {
                                let id = stop.id
                                rules.wrappedValue.stops.removeAll { $0.id == id }
                            }
                            .buttonStyle(.borderless)
                            .font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    Button {
                        let stops = rules.wrappedValue.stops
                        let used = Set(stops.compactMap { Int($0.threshold) })
                        let threshold = (120...998).first { !used.contains($0) } ?? 120
                        rules.wrappedValue.stops.append(.init(threshold: String(threshold), color: 0xFF9628))
                    } label: {
                        Label("添加车速阈值", systemImage: "plus")
                    }
                    .disabled(rules.wrappedValue.stops.count >= DisplayRules.limit)
                    if rules.wrappedValue.encoded == nil {
                        Text("请输入 0–998 的整数，同一车速只能设一个阈值。")
                            .font(.caption).foregroundStyle(.orange)
                    }
                } header: {
                    Text("速度数字颜色")
                } footer: {
                    Text("车速超过阈值时，使用已超过的最高阈值对应的颜色。")
                }
            } else {
                Section("显示与开机") {
                    Text("显示设置暂未读到，可下拉刷新。").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func color(_ rgb: Binding<UInt32>) -> Binding<Color> {
        Binding(
            get: {
                let value = rgb.wrappedValue
                return Color(red: Double((value >> 16) & 255) / 255,
                             green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
            },
            set: { value in
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                guard UIColor(value).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
                func byte(_ c: CGFloat) -> UInt32 { UInt32((min(max(c, 0), 1) * 255).rounded()) }
                rgb.wrappedValue = (byte(r) << 16) | (byte(g) << 8) | byte(b)
            }
        )
    }
}
