import SwiftUI
import WatchKit

@main
struct SleepAlarmApp: App {
    @WKApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = NightStore.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .onAppear { store.closeStaleNight() }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: NightStore

    var body: some View {
        NavigationStack {
            switch store.current?.phase {
            case .some(.recording), .some(.asleep), .some(.ringing):
                NightView()
            case .some(.finished):
                MorningView()
            case .none:
                SetupView()
            }
        }
    }
}
