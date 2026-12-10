import SwiftUI

@main
struct WemateApp: App {
    @StateObject private var ble: BLEClient
    @StateObject private var session: DeviceSession

    init() {
        let b = BLEClient()
        _ble = StateObject(wrappedValue: b)
        _session = StateObject(wrappedValue: DeviceSession(ble: b))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(ble)
                .environmentObject(session)
                .preferredColorScheme(.dark)
                .tint(Theme.red)
        }
    }
}

enum Theme {
    static let red = Color(red: 0.91, green: 0.20, blue: 0.20)
    static let bg = Color(red: 0.055, green: 0.063, blue: 0.078)
}

struct RootView: View {
    @EnvironmentObject var session: DeviceSession

    var body: some View {
        NavigationStack {
            if session.phase == .idle {
                DeviceListView()
            } else {
                DeviceView()
            }
        }
    }
}
