import SwiftUI
import SleepOnsetCore

/// 시작 화면: 목표 수면시간 N, 최대 기상 시각(선택), 시작 버튼
struct SetupView: View {
    @AppStorage("sleepHours") private var hours = 7.0
    @AppStorage("useLatestWake") private var useLatestWake = true
    @AppStorage("latestWake") private var latestWakeStamp = SetupView.defaultLatestWake().timeIntervalSinceReferenceDate
    @State private var errorText: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text("잠든 뒤").font(.footnote).foregroundStyle(.secondary)
                Stepper(value: $hours, in: 1...11, step: 0.5) {
                    Text(hoursText).font(.title2.monospacedDigit())
                }
                Toggle("최대 기상 시각", isOn: $useLatestWake)
                if useLatestWake {
                    DatePicker("기상 한도", selection: latestWakeBinding, displayedComponents: .hourAndMinute)
                }
                let plan = AlarmPlanner.plan(start: Date(), sleepDuration: hours * 3600,
                    latestWake: useLatestWake ? nextOccurrence(of: latestWakeBinding.wrappedValue) : nil,
                    latencyHistory: NightStore.shared.history.latencies)
                Text("예상 알람 \(shortTime(plan.windowStart))~\(shortTime(AlarmPlanner.cutoff(plan)))")
                    .font(.footnote).monospacedDigit()
                if AlarmPlanner.cutoff(plan) < plan.start.addingTimeInterval(hours * 3600) {
                    Text("기상 한도 때문에 목표 시간보다 일찍 울려요").font(.footnote).foregroundStyle(.orange)
                }
                Button("시작") { start() }
                    .buttonStyle(.borderedProminent)
                #if DEBUG
                Button("3분 뒤 진동 테스트") {
                    start(test: true)
                }.font(.footnote)
                #endif
                if let errorText {
                    Text(errorText).font(.footnote).foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("수면 알람")
    }

    private var hoursText: String {
        let h = Int(hours)
        return hours.truncatingRemainder(dividingBy: 1) == 0 ? "\(h)시간" : "\(h)시간 30분"
    }

    private var latestWakeBinding: Binding<Date> {
        Binding(get: { Date(timeIntervalSinceReferenceDate: latestWakeStamp) },
                set: { latestWakeStamp = $0.timeIntervalSinceReferenceDate })
    }

    static func defaultLatestWake() -> Date {
        Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
    }

    /// 고른 시:분을 '지금 이후 가장 가까운 그 시각' 으로
    private func nextOccurrence(of time: Date) -> Date {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        return Calendar.current.nextDate(after: Date(), matching: c, matchingPolicy: .nextTime) ?? time
    }

    private func start(test: Bool = false) {
        let latest = useLatestWake ? nextOccurrence(of: latestWakeBinding.wrappedValue) : nil
        do {
            try NightController.shared.startNight(sleepDuration: test ? 180 : hours * 3600, latestWake: test ? Date().addingTimeInterval(31 * 60) : latest)
            errorText = nil
        } catch NightController.StartError.recorderUnavailable {
            errorText = "이 워치는 백그라운드 움직임 기록을 지원하지 않아요"
        } catch NightController.StartError.saveFailed {
            errorText = "저장에 실패해 알람을 예약하지 못했어요"
        } catch {
            errorText = "동작 및 피트니스 권한이 필요해요"
        }
    }
}
