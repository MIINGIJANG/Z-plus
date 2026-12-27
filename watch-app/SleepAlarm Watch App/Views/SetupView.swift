import SwiftUI
import SleepOnsetCore
import WatchKit

/// 시작 화면: 목표 수면시간 N, 최대 기상 시각(선택), 시작 버튼
struct SetupView: View {
    @EnvironmentObject private var store: NightStore
    @AppStorage("sleepHours") private var hours = 7.0
    @AppStorage("useLatestWake") private var useLatestWake = true
    @AppStorage("latestWake") private var latestWakeStamp = SetupView.defaultLatestWake().timeIntervalSinceReferenceDate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var errorText: String?
    @State private var showWakeSettings = false
    @State private var batteryWarning: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 5) {
                Text("잠든 뒤").font(.caption).foregroundStyle(.secondary)
                Stepper(value: $hours, in: 1...11, step: 0.5) {
                    Text(hoursText)
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                }
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        showWakeSettings.toggle()
                    }
                } label: {
                    HStack {
                        LabeledContent("기상 한도",
                            value: useLatestWake ? shortTime(latestWakeBinding.wrappedValue) : "없음")
                        Image(systemName: showWakeSettings ? "chevron.up" : "chevron.down")
                            .font(.caption2).accessibilityHidden(true)
                    }
                    .font(.footnote)
                }
                .accessibilityHint(showWakeSettings ? "설정을 접어요" : "이 화면에서 기상 한도를 펼쳐요")
                if showWakeSettings {
                    Toggle("한도 사용", isOn: $useLatestWake)
                    if useLatestWake {
                        DatePicker("기상 한도", selection: latestWakeBinding, displayedComponents: .hourAndMinute)
                    }
                }
                let plan = AlarmPlanner.plan(start: Date(), sleepDuration: hours * 3600,
                    latestWake: useLatestWake ? nextOccurrence(of: latestWakeBinding.wrappedValue) : nil,
                    latencyHistory: store.profile.latencies)
                Text("예상 \(shortTime(plan.windowStart))–\(shortTime(AlarmPlanner.cutoff(plan)))")
                    .font(.footnote).monospacedDigit()
                    .frame(maxWidth: .infinity)
                    .lineLimit(1).minimumScaleFactor(0.7).padding(.vertical, 5)
                    .background(SleepPalette.panel, in: RoundedRectangle(cornerRadius: 14))
                if AlarmPlanner.cutoff(plan) < plan.start.addingTimeInterval(hours * 3600) {
                    Text("기상 한도 때문에 목표 시간보다 일찍 울려요").font(.footnote).foregroundStyle(.orange)
                }
                if let errorText { Text(errorText).font(.footnote).foregroundStyle(.red) }
                Button { start() } label: { Label("수면 시작", systemImage: "moon.fill") }
                    .buttonStyle(SleepActionStyle())
                NavigationLink("자동 보정 · \(store.profile.pairs.count)밤") { LearningView() }
                if !SleepHealthComparer.shared.enabled {
                    Button("건강 앱 연결") { Task { await SleepHealthComparer.shared.connect() } }
                }
                Text(store.healthStatus).font(.caption2)
                Text("움직임 원본은 워치에 7일간 보관해요.").font(.caption2)
                #if DEBUG
                Button("3분 뒤 진동 테스트") {
                    start(test: true)
                }.font(.footnote)
                #endif

            }
        }
        .alert("배터리와 착용 상태 확인", isPresented: Binding(
            get: { batteryWarning != nil },
            set: { if !$0 { batteryWarning = nil } }
        )) {
            Button("돌아가기", role: .cancel) {}
            Button("계속 시작") { start(checkBattery: false) }
        } message: {
            Text(batteryWarning ?? "")
        }
        .navigationTitle("수면 알람")
        .navigationBarTitleDisplayMode(.inline)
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

    private func start(test: Bool = false, checkBattery: Bool = true) {
        if !test && checkBattery {
            let device = WKInterfaceDevice.current()
            let wasMonitoring = device.isBatteryMonitoringEnabled
            device.isBatteryMonitoringEnabled = true
            let level = device.batteryLevel
            let charging = device.batteryState == .charging || device.batteryState == .full
            device.isBatteryMonitoringEnabled = wasMonitoring
            if charging {
                batteryWarning = "손목에 착용한 다음 시작하는 것이 좋아요."
                return
            }
            if level >= 0 && level <= 0.15 {
                batteryWarning = "밤중에 워치가 꺼질 수 있어요."
                return
            }
        }
        let latest = useLatestWake ? nextOccurrence(of: latestWakeBinding.wrappedValue) : nil
        do {
            try NightController.shared.startNight(sleepDuration: test ? 180 : hours * 3600, latestWake: test ? Date().addingTimeInterval(31 * 60) : latest)
            errorText = nil
        } catch NightController.StartError.recorderUnavailable {
            errorText = "이 워치는 백그라운드 움직임 기록을 지원하지 않아요"
        } catch NightController.StartError.tooSoon {
            errorText = "기상 한도를 1분보다 더 뒤로 설정해 주세요"
        } catch NightController.StartError.saveFailed {
            errorText = "저장에 실패해 알람을 예약하지 못했어요"
        } catch {
            errorText = "동작 및 피트니스 권한이 필요해요"
        }
    }
}
