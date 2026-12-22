import SwiftUI
import WatchKit

enum SleepPalette {
    static let accent = Color(red: 1, green: 0.64, blue: 0.23)
    static let dawn = Color(red: 1, green: 0.85, blue: 0.63)
    static let panel = Color(red: 0.12, green: 0.12, blue: 0.13)
}

@main
struct SleepAlarmApp: App {
    @WKApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = NightStore.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .tint(SleepPalette.accent)
                .task(id: scenePhase) {
                    guard scenePhase == .active else { return }
                    SleepHealthComparer.shared.observe()
                    await store.maintain(budget: 4)
                }
        }
    }
}

struct RootView: View {
    @AppStorage("completedWelcome") private var completedWelcome = false
    @EnvironmentObject var store: NightStore

    var body: some View {
        NavigationStack {
            switch store.current?.phase {
            case .some(.recording), .some(.asleep), .some(.ringing):
                NightView()
            case .some(.finished):
                MorningView()
            case .none:
                if completedWelcome {
                    SetupView()
                } else {
                    WelcomeView { completedWelcome = true }
                }
            }
        }
    }
}

private struct WelcomeView: View {
    let onContinue: () -> Void
    @EnvironmentObject private var store: NightStore
    @State private var connecting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                Label("잠든 뒤에 깨워요", systemImage: "moon.fill")
                    .font(.headline).foregroundStyle(SleepPalette.accent)
                Text("누웠을 때 수면 시작을 누르세요. 손목 움직임으로 잠든 시각을 추정해요.")
                Text("수면 읽기를 허용하면 다음 날 건강 앱과 자동으로 비교해요.")
                    .foregroundStyle(.secondary)
                Button(connecting ? "연결 중…" : "건강 앱 연결") {
                    connecting = true
                    Task {
                        await SleepHealthComparer.shared.connect()
                        connecting = false
                    }
                }.disabled(connecting)
                Text(store.healthStatus).foregroundStyle(.secondary)
                Button("취침 설정") { onContinue() }
                    .buttonStyle(.borderedProminent).foregroundStyle(.black)
                    .disabled(connecting)
            }.font(.footnote)
        }
        .navigationTitle("첫 사용")
        .navigationBarTitleDisplayMode(.inline)
    }
}
