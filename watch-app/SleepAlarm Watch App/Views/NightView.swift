import SleepOnsetCore
import SwiftUI

/// 밤중 화면: 지금 상태, 잠든 시각, 예상 알람, 취소
struct NightView: View {
    @EnvironmentObject var store: NightStore

    var body: some View {
        if let night = store.current {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let message = store.storageError { Text(message).foregroundStyle(.orange) }
                    row("시작", night.plan.start)
                    if let onset = night.engine.onsetDate {
                        row("잠든 시각", onset)
                    } else {
                        Text("잠든 시점 확인 중").foregroundStyle(.secondary)
                    }
                    if let d = night.decision {
                        row("알람", d.ringAt)
                    } else {
                        Text("알람 창 \(shortTime(night.plan.windowStart))~\(shortTime(AlarmPlanner.cutoff(night.plan)))")
                            .font(.footnote)
                    }
                    if let last = night.lastCheck {
                        Text("마지막 확인 \(shortTime(last)) · \(night.checkCount)회").font(.footnote).foregroundStyle(.secondary)
                    }
                    if night.phase == .ringing {
                        Button("알람 끄기") { NightController.shared.stopAlarm() }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("취소", role: .destructive) { NightController.shared.cancelNight() }
                    }
                }
            }
            .navigationTitle(night.phase == .recording ? "기록 중" : "잠듦")
        }
    }

    private func row(_ label: String, _ date: Date) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(shortTime(date)).monospacedDigit()
        }
    }
}

func shortTime(_ d: Date) -> String {
    d.formatted(date: .omitted, time: .shortened)
}
