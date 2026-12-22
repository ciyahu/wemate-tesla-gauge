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
        return "\(sweep ? 1 : 0);0;\(String(format: "%06X", baseColor))\(suffix)"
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
    private enum PickerTarget: Identifiable {
        case base
        case stop(UUID)
        var id: String {
            switch self {
            case .base: return "base"
            case .stop(let uuid): return uuid.uuidString
            }
        }
    }

    @Binding var draft: DisplayRules?
    @State private var pickerTarget: PickerTarget?

    var body: some View {
        Group {
            if let rules = Binding($draft) {
                Section {
                    Toggle("开机扫表", isOn: rules.sweep)
                } header: {
                    Label("显示与开机", systemImage: "display")
                }
                Section {
                    HStack(spacing: 12) {
                        colorSquare(rules.wrappedValue.baseColor) {
                            pickerTarget = .base
                        }
                        Text("默认  0 km/h")
                            .font(.system(.title3, design: .rounded).weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(Self.swiftColor(rules.wrappedValue.baseColor))
                            .onTapGesture { pickerTarget = .base }
                        Spacer()
                        Text("点色块改色")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)

                    ForEach(rules.stops) { $stop in
                        let targetColor = Self.swiftColor(stop.color)
                        HStack(spacing: 12) {
                            colorSquare(stop.color) {
                                pickerTarget = .stop(stop.id)
                            }
                            HStack(spacing: 4) {
                                TextField("0–998", text: Binding(
                                    get: { stop.threshold },
                                    set: { stop.threshold = String($0.filter { $0.isASCII && $0.isNumber }.prefix(3)) }
                                ))
                                .keyboardType(.numberPad)
                                .font(.system(.title3, design: .rounded).weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(targetColor)
                                .frame(width: 56)
                                .accessibilityLabel("变色阈值")
                                Text("km/h")
                                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                                    .foregroundStyle(targetColor)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                let id = stop.id
                                rules.wrappedValue.stops.removeAll { $0.id == id }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.subheadline)
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 2)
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
                    Text("点击色块选颜色，点击速度数值改阈值。车速超过阈值时，使用已超过的最高阈值对应的颜色。")
                }
                .sheet(item: $pickerTarget) { target in
                    NativeColorPickerSheet(rgb: bindingFor(target, rules: rules))
                        .ignoresSafeArea()
                }
            } else {
                Section("显示与开机") {
                    Text("显示设置暂未读到，可下拉刷新。").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func colorSquare(_ rgb: UInt32, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Self.swiftColor(rgb))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.white.opacity(0.28), lineWidth: 1)
                )
                .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选择颜色")
    }

    private func bindingFor(_ target: PickerTarget, rules: Binding<DisplayRules>) -> Binding<UInt32> {
        switch target {
        case .base:
            return rules.baseColor
        case .stop(let id):
            return Binding(
                get: { rules.wrappedValue.stops.first(where: { $0.id == id })?.color ?? 0xFFFFFF },
                set: { newValue in
                    if let idx = rules.wrappedValue.stops.firstIndex(where: { $0.id == id }) {
                        rules.wrappedValue.stops[idx].color = newValue
                    }
                }
            )
        }
    }

    static func swiftColor(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 255) / 255,
              green: Double((value >> 8) & 255) / 255,
              blue: Double(value & 255) / 255)
    }

    static func uiColor(_ value: UInt32) -> UIColor {
        UIColor(red: CGFloat((value >> 16) & 255) / 255,
                green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255,
                alpha: 1)
    }

    static func rgbFrom(_ color: UIColor) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return 0xFFFFFF }
        func byte(_ c: CGFloat) -> UInt32 { UInt32((min(max(c, 0), 1) * 255).rounded()) }
        return (byte(r) << 16) | (byte(g) << 8) | byte(b)
    }
}

private struct NativeColorPickerSheet: UIViewControllerRepresentable {
    @Binding var rgb: UInt32

    func makeCoordinator() -> Coordinator { Coordinator(rgb: $rgb) }

    func makeUIViewController(context: Context) -> UIColorPickerViewController {
        let vc = UIColorPickerViewController()
        vc.supportsAlpha = false
        vc.selectedColor = DisplaySettings.uiColor(rgb)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: UIColorPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIColorPickerViewControllerDelegate {
        @Binding var rgb: UInt32
        init(rgb: Binding<UInt32>) { _rgb = rgb }
        func colorPickerViewControllerDidSelectColor(_ viewController: UIColorPickerViewController) {
            rgb = DisplaySettings.rgbFrom(viewController.selectedColor)
        }
        func colorPickerViewController(_ viewController: UIColorPickerViewController,
                                       didSelect color: UIColor,
                                       continuously: Bool) {
            rgb = DisplaySettings.rgbFrom(color)
        }
    }
}
