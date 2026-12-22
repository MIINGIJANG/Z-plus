import WatchKit
import WidgetKit

final class AppDelegate: NSObject, WKApplicationDelegate {

    func applicationDidFinishLaunching() {
        MainActor.assumeIsolated { SleepHealthComparer.shared.observe() }
    }

    /// 백그라운드 새로고침 등. 일이 끝나면 반드시 setTaskCompleted 를 불러야 한다.
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            if let refresh = task as? WKApplicationRefreshBackgroundTask {
                Task { @MainActor in
                    await NightController.shared.handleRefresh()
                    refresh.setTaskCompletedWithSnapshot(false)
                }
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }

    /// 예약한 스마트 알람 세션 시각이 되어 시스템이 앱을 깨움. 여기서 delegate 를 안 걸면 세션이 끝난다.
    func handle(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        MainActor.assumeIsolated {
            NightController.shared.adopt(extendedRuntimeSession)
        }
    }
}
