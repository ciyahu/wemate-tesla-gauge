import SwiftUI

struct DeviceListView: View {
    @EnvironmentObject var ble: BLEClient
    @EnvironmentObject var session: DeviceSession

    private var visible: [FoundDevice] {
        ble.found
            .filter { $0.lastSeen > Date().addingTimeInterval(-15) }
            .sorted { $0.rssi > $1.rssi }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            List {
                Section {
                    if !ble.powered {
                        Label("请打开蓝牙，并允许 Wemate 使用蓝牙", systemImage: "antenna.radiowaves.left.and.right.slash")
                            .foregroundStyle(.secondary)
                    } else if visible.isEmpty {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("正在寻找仪表…").foregroundStyle(.secondary)
                        }
                    }
                    ForEach(visible) { d in
                        Button {
                            Task { await session.open(d) }
                        } label: {
                            HStack {
                                Image(systemName: d.isUpgradeMode ? "arrow.down.circle.fill" : "gauge.with.dots.needle.67percent")
                                    .font(.title2)
                                    .foregroundStyle(d.isUpgradeMode ? .orange : Theme.red)
                                    .frame(width: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(d.name).font(.headline)
                                    Text(d.isUpgradeMode ? "升级模式" : "仪表")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                SignalBars(rssi: d.rssi)
                            }
                            .padding(.vertical, 4)
                        }
                        .foregroundStyle(.primary)
                    }
                } header: {
                    Text("附近的仪表")
                } footer: {
                    Text("仪表通电后会广播 WeMate-XXXX。第一次连接时，仪表屏幕上会显示 6 位配对码。")
                }
            }
        }
        .navigationTitle("Wemate")
        .onAppear { ble.startScan() }
    }
}

struct SignalBars: View {
    let rssi: Int
    var body: some View {
        let level = rssi > -60 ? 3 : rssi > -75 ? 2 : 1
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i <= level ? Color.primary : Color.secondary.opacity(0.3))
                    .frame(width: 4, height: CGFloat(4 + i * 4))
            }
        }
    }
}
