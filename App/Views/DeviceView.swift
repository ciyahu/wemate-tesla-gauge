import SwiftUI

struct DeviceView: View {
    @EnvironmentObject var session: DeviceSession

    var body: some View {
        Group {
            switch session.phase {
            case .idle, .connecting:
                VStack(spacing: 16) {
                    ProgressView()
                    Text("正在连接 \(session.device?.name ?? "仪表")…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .needPin:
                PinView()
            case .failed(let why):
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                    Text(why).multilineTextAlignment(.center)
                    Button("重试") {
                        if let d = session.device { Task { await session.open(d) } }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .done(let text):
                VStack(spacing: 16) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 54)).foregroundStyle(.green)
                    Text(text).multilineTextAlignment(.center)
                    Button("返回") { session.close() }
                        .buttonStyle(.borderedProminent)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready:
                VStack(spacing: 0) {
                    Picker("", selection: $session.activeTab) {
                        Text("设置").tag(0)
                        Text("升级").tag(1)
                        Text("日志").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.bottom, 6)
                    .disabled(session.busy || session.upgrading)
                    if session.activeTab == 0 { SettingsView() }
                    else if session.activeTab == 1 { UpgradeView() }
                    else { DisconnectLogView() }
                }
            case .upgradeMode:
                UpgradeView()
            }
        }
        .navigationTitle(session.baseName.isEmpty ? "仪表" : session.baseName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("断开") { session.close() }
                    .disabled(session.upgrading)
            }
        }
    }
}

struct PinView: View {
    @EnvironmentObject var session: DeviceSession
    @State private var pin = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "lock.shield").font(.system(size: 44)).foregroundStyle(Theme.red)
            Text("输入仪表上显示的配对码").font(.title3.bold())
            Text("配对码 60 秒内有效。配对一次后，这台手机以后连接不用再输。")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            TextField("6 位数字", text: $pin)
                .keyboardType(.numberPad)
                .font(.system(size: 34, weight: .semibold, design: .monospaced))
                .multilineTextAlignment(.center)
                .focused($focused)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08)))
                .onChange(of: pin) { v in pin = String(v.filter(\.isNumber).prefix(6)) }
            if let m = session.message {
                Text(m).font(.footnote).foregroundStyle(.orange)
            }
            Button {
                Task { await session.submitPin(pin) }
            } label: {
                Text("确定").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(pin.count != 6 || session.busy)
            Button("重新获取配对码") {
                pin = ""
                Task {
                    do { try await session.requestPin() } catch { session.message = error.localizedDescription }
                }
            }
            .font(.footnote)
            Spacer()
        }
        .padding(24)
        .onAppear { focused = true }
    }
}
