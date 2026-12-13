import SwiftUI

struct BrightnessSlot: Identifiable {
    static let limit = 8
    static var defaults: [Self] {
        [Self(minute: 7 * 60, percent: 100), Self(minute: 19 * 60, percent: 30)]
    }

    let id = UUID()
    var minute: Int
    var percent: Int

    static func decode(_ text: String) -> [Self] {
        text.split(separator: ",").compactMap { item in
            let parts = item.split(separator: "=")
            guard parts.count == 2, let percent = Int(parts[1]), (10...100).contains(percent) else { return nil }
            let time = parts[0].split(separator: ":")
            guard time.count == 2, let hour = Int(time[0]), let minute = Int(time[1]),
                  (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
            return Self(minute: hour * 60 + minute, percent: percent)
        }
    }

    static func encode(_ slots: [Self]) -> String {
        slots.sorted { $0.minute < $1.minute }.map {
            String(format: "%02d:%02d=%d", $0.minute / 60, $0.minute % 60, $0.percent)
        }.joined(separator: ",")
    }
}

struct BrightnessScheduleRows: View {
    @Binding var slots: [BrightnessSlot]
    private let clockZone = TimeZone(secondsFromGMT: 0) ?? .current

    var body: some View {
        ForEach($slots) { $slot in
            VStack(alignment: .leading, spacing: 8) {
                DatePicker("时间", selection: Binding(
                    get: { Date(timeIntervalSince1970: TimeInterval(slot.minute * 60)) },
                    set: { date in
                        var calendar = Calendar(identifier: .gregorian)
                        calendar.timeZone = clockZone
                        slot.minute = calendar.component(.hour, from: date) * 60
                            + calendar.component(.minute, from: date)
                    }
                ), displayedComponents: .hourAndMinute)
                .environment(\.timeZone, clockZone)
                LabeledContent("亮度", value: "\(slot.percent)%")
                Slider(value: Binding(
                    get: { Double(slot.percent) },
                    set: { slot.percent = Int($0) }
                ), in: 10...100, step: 1) { Text("亮度") }
                Button("移除此时段", role: .destructive) {
                    let id = slot.id
                    slots.removeAll { $0.id == id }
                }
                .buttonStyle(.borderless)
                .font(.footnote)
            }
        }
        if Set(slots.map(\.minute)).count != slots.count {
            Text("每个时段的开始时间必须不同。").font(.caption).foregroundStyle(.orange)
        }
        Button {
            let used = Set(slots.map(\.minute))
            let start = 12 * 60
            let minute = (start..<1440).first { !used.contains($0) } ?? start
            slots.append(BrightnessSlot(minute: minute, percent: 60))
        } label: {
            Label("添加时段", systemImage: "plus")
        }
        .disabled(slots.count >= BrightnessSlot.limit)
        Text("定时亮度按车辆时间切换。").font(.caption).foregroundStyle(.secondary)
    }
}
