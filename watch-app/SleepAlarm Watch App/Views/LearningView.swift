import SwiftUI
import SleepOnsetCore

struct LearningView: View {
    @EnvironmentObject private var store: NightStore
    @State private var busy = false

    var body: some View {
        let profile = store.profile
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                Text("유효 기록 \(profile.pairs.count)밤").foregroundStyle(SleepPalette.accent)
                Text(profile.offset == 0 ? "입면 보정 대기" : "다음 보정 \(signedMinutes(profile.offset))")
                    .font(.headline)
                if let before = profile.rawMAE, let after = profile.trialMAE {
                    Text("과거 순차 검증 · 평균 오차")
                    Text(String(format: "%.1f분 → %.1f분", before/60, after/60))
                }
                Text("5밤 학습 후 최소 4밤에서 개선될 때만 최대 10분 보정해요.").foregroundStyle(.secondary)
                if busy {
                    ProgressView("수면 기록 확인 중")
                } else {
                    Text(store.healthStatus)
                }
                if store.deliveryWarning {
                    Text("백그라운드 수신 불가 · 앱을 열 때 다시 비교해요").foregroundStyle(.orange)
                }
                Button(busy ? "확인 중…" : (SleepHealthComparer.shared.enabled ? "지금 다시 비교" : "건강 앱 연결")) {
                    busy = true
                    Task {
                        await SleepHealthComparer.shared.connect()
                        busy = false
                    }
                }.disabled(busy)
                Text("수면 읽기를 허용하면 워치에서 자동 비교해요. 원시 움직임은 7일, 요약은 30밤 보관해요.")
                if let error = store.storageError { Text(error).foregroundStyle(.orange) }
                if store.motionWarning { Text("움직임 저장 실패").foregroundStyle(.orange) }
                ForEach(Array(store.finished.suffix(7).reversed()), id: \.plan.start) { night in
                    Divider()
                    Text(night.plan.start.formatted(date: .abbreviated, time: .shortened))
                    NightComparison(night: night)
                }
            }.font(.footnote)
        }.navigationTitle("자동 보정")
    }
}

func signedMinutes(_ seconds: TimeInterval) -> String {
    String(format: "%+.1f분", seconds/60)
}

struct NightComparison: View {
    let night: NightStore.Night
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("취침 시작 \(shortTime(night.plan.start))")
            if let raw = night.engine.onsetDate {
                Text("원래 추정 \(shortTime(raw))")
                if let adjusted = night.estimate {
                    Text("사용한 입면 \(shortTime(adjusted))")
                    if let ref = night.reference {
                        Text(night.correctedOnset == nil ? "건강 앱 기준 오차" : "직접 수정 기준 오차")
                        Text("\(signedMinutes(raw.timeIntervalSince(ref))) → \(signedMinutes(adjusted.timeIntervalSince(ref)))")
                    }
                }
            }
            if let hk = night.healthKitOnset { Text("건강 앱 \(shortTime(hk))") }
            if let user = night.correctedOnset { Text("직접 수정 \(shortTime(user))") }
            Text(night.reference == nil ? "비교 자료 대기" : (night.pair == nil ? "학습 제외" : "보정 자료 반영"))
                .foregroundStyle(SleepPalette.accent)
            Text("입면 활동량 \(night.engine.motion?.count ?? 0)구간")
            Text("원시 샘플 \(night.rawSamples ?? 0)개 · 빈 구간 \(night.emptyBlocks ?? 0)개")
            if night.rawComplete != true { Text("원시 자료 일부 미수집").foregroundStyle(.secondary) }
        }.font(.caption2).monospacedDigit()
    }
}
