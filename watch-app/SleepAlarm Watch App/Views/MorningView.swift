import SleepOnsetCore
import SwiftUI

/// 아침 화면: 감지한 잠든 시각과 알람 이유를 보여 주고, 틀렸으면 고친다.
/// 고친 값(또는 건강 앱 기록)은 다음 밤 알람 창 위치를 정하는 데 쓰인다.
struct MorningView: View {
    @EnvironmentObject var store: NightStore
    @State private var invalidTime = false
    @State private var editing = false
    @State private var edited = Date()

    var body: some View {
        if let night = store.current {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let onset = night.correctedOnset ?? night.engine.onsetDate {
                        Text("잠든 시각 \(shortTime(onset))").font(.headline)
                    } else {
                        Text("잠든 시점을 못 찾았어요").font(.headline)
                    }
                    if let rang = night.rangAt {
                        Text("알람 \(shortTime(rang))").font(.footnote)
                    } else {
                        Text("알람 실행 기록이 없어요. 기본 시계 알람을 확인하세요.").foregroundStyle(.orange)
                    }
                    if let message = store.storageError { Text(message).foregroundStyle(.orange) }
                    if let rang = night.rangAt, let decision = night.decision,
                       abs(rang.timeIntervalSince(decision.ringAt)) < 60 {
                        let reason = decision.reason
                        Text(Self.explain(reason)).font(.footnote).foregroundStyle(.secondary)
                    }
                    if let hk = night.healthKitOnset {
                        Text("건강 앱 기록 \(shortTime(hk))").font(.footnote)
                    }
                    if editing {
                        DatePicker("실제 잠든 시각", selection: $edited, displayedComponents: .hourAndMinute)
                        if invalidTime { Text("취침 시작부터 기상 사이로 골라 주세요").foregroundStyle(.orange) }
                        Button("저장") {
                            var n = night
                            guard let t = AlarmPlanner.correctedTime(edited, from: night.plan.start,
                                through: min(Date(), night.rangAt ?? night.plan.windowEnd)) else {
                                invalidTime = true
                                return
                            }
                            invalidTime = false
                            n.correctedOnset = t
                            store.save(n)
                            editing = false
                        }
                    } else {
                        Button("잠든 시각 고치기") {
                            edited = night.correctedOnset ?? night.engine.onsetDate ?? night.plan.start
                            editing = true
                        }
                    }
                    Button("건강 앱과 비교") {
                        Task {
                            let hk = await SleepHealthComparer.firstAsleep(after: night.plan.start)
                            guard var n = store.current, n.plan.start == night.plan.start,
                                  n.phase == .finished, let hk, hk >= n.plan.start,
                                  hk <= (n.rangAt ?? n.plan.windowEnd) else { return }
                            n.healthKitOnset = hk
                            store.save(n)
                        }
                    }
                    Button("확인") { store.archiveCurrent() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .navigationTitle("지난밤")
        }
    }

    static func explain(_ r: AlarmPlanner.Reason) -> String {
        switch r {
        case .onTarget: return "잠든 시각 + 목표 시간에 울렸어요"
        case .clampedToWindowStart: return "평소보다 빨리 잠들어서 조금 늦게 울렸어요"
        case .clampedToWindowEnd: return "평소보다 늦게 잠들어서 조금 일찍 울렸어요"
        case .latestWake: return "최대 기상 시각을 넘기지 않도록 앞당겼어요"
        case .noOnsetFallback: return "잠든 시점을 못 찾아 시작 시각 기준으로 울렸어요"
        }
    }
}
