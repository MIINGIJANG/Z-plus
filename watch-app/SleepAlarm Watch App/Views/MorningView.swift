import SleepOnsetCore
import SwiftUI

/// 아침 화면: 감지한 잠든 시각과 알람 이유를 보여 주고, 틀렸으면 고친다.
/// 고친 값(또는 건강 앱 기록)은 다음 밤 알람 창 위치를 정하는 데 쓰인다.
struct MorningView: View {
    @EnvironmentObject var store: NightStore
    @State private var showComparison = false
    var body: some View {
        if let night = store.current {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let onset = night.correctedOnset ?? night.estimate {
                        Label(night.correctedOnset == nil ? "잠든 시각" : "수정한 입면 시각", systemImage: night.correctedOnset == nil ? "moon.fill" : "checkmark.circle.fill").font(.caption).foregroundStyle(SleepPalette.accent)
                        Text(shortTime(onset))
                            .font(.system(size: 36, weight: .semibold, design: .rounded))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                    } else {
                        Text("잠든 시점을 못 찾았어요").font(.headline)
                    }
                    if let rang = night.rangAt {
                        Label("알람 \(shortTime(rang))", systemImage: "sunrise.fill").font(.headline).foregroundStyle(SleepPalette.dawn)
                    } else {
                        Text("알람 실행 기록이 없어요. 기본 시계 알람을 확인하세요.").foregroundStyle(.orange)
                    }
                    if let message = store.storageError { Text(message).foregroundStyle(.orange) }
                    if let rang = night.rangAt, let decision = night.decision,
                       abs(rang.timeIntervalSince(decision.ringAt)) < 60 {
                        let reason = decision.reason
                        Text(Self.explain(reason)).font(.footnote).foregroundStyle(.secondary)
                    }
                    Button(showComparison ? "비교 상세 접기" : "건강 앱 비교 상세") {
                        showComparison.toggle()
                    }
                    if showComparison { NightComparison(night: night) }
                    NavigationLink("잠든 시각 고치기") {
                        EditOnsetView(night: night)
                    }
                    if !SleepHealthComparer.shared.enabled {
                        Button("건강 앱 연결") { Task { await SleepHealthComparer.shared.connect() } }
                    }
                    Text(store.healthStatus).font(.caption2)
                    NavigationLink("자동 보정 상세") { LearningView() }
                    Button("확인") { store.archiveCurrent() }
                        .buttonStyle(SleepActionStyle())
                }
            }
            .navigationTitle("지난밤")
            .navigationBarTitleDisplayMode(.inline)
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

private struct EditOnsetView: View {
    @EnvironmentObject private var store: NightStore
    @Environment(\.dismiss) private var dismiss
    @State private var edited: Date
    @State private var invalidTime = false
    private let nightStart: Date

    init(night: NightStore.Night) {
        nightStart = night.plan.start
        _edited = State(initialValue: night.correctedOnset ?? night.estimate ?? night.plan.start)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 9) {
                DatePicker("실제 잠든 시각", selection: $edited, displayedComponents: .hourAndMinute)
                    .onChange(of: edited) { invalidTime = false }
                if invalidTime {
                    Text("취침 시작부터 기상 사이로 골라 주세요")
                        .font(.footnote).foregroundStyle(.orange)
                }
                if let error = store.storageError { Text(error).font(.footnote).foregroundStyle(.orange) }
                Button("저장") { save() }
                    .buttonStyle(SleepActionStyle())
            }
        }
        .navigationTitle("입면 시각 수정")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func save() {
        guard var night = store.current, night.plan.start == nightStart else { return }
        guard let time = AlarmPlanner.correctedTime(edited, from: nightStart,
            through: min(Date(), night.rangAt ?? night.plan.windowEnd)) else {
            invalidTime = true
            return
        }
        night.correctedOnset = time
        if store.save(night) { dismiss() }
    }
}
