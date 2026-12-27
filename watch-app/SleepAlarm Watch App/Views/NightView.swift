import SleepOnsetCore
import SwiftUI

/// 밤중 화면: 지금 상태, 잠든 시각, 예상 알람, 취소
struct NightView: View {
    @EnvironmentObject var store: NightStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmCancel = false

    var body: some View {
        if let night = store.current {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let message = store.storageError { Text(message).foregroundStyle(.orange) }
                    if night.phase == .ringing {
                        VStack(spacing: 7) {
                            Image(systemName: "sunrise.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(SleepPalette.accent)
                                .accessibilityHidden(true)
                            Text("일어날 시간이에요").font(.caption).foregroundStyle(.secondary)
                            if let time = night.rangAt ?? night.decision?.ringAt {
                                Text(shortTime(time))
                                    .font(.system(size: 42, weight: .semibold, design: .rounded))
                                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
                            }
                            Button("알람 끄기") { NightController.shared.stopAlarm() }
                                .buttonStyle(SleepActionStyle())
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(night.decision == nil ? "예상 알람 범위" : "예정 알람",
                                  systemImage: "bell")
                                .font(.caption)
                                .foregroundStyle(SleepPalette.accent)
                            if let time = night.decision?.ringAt {
                                Text(shortTime(time))
                                    .contentTransition(.numericText())
                                    .font(.system(size: 36, weight: .semibold, design: .rounded))
                            } else {
                                Text("\(shortTime(night.plan.windowStart))–\(shortTime(AlarmPlanner.cutoff(night.plan)))")
                                    .font(.title3.weight(.semibold))
                            }
                        }
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                        .background(SleepPalette.panel, in: RoundedRectangle(cornerRadius: 15))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: night.decision?.ringAt)
                    }
                    if night.phase != .ringing {
                        row("시작", night.plan.start)
                        if let onset = night.estimate {
                            row("잠든 시각", onset)
                        } else {
                            if night.checkCount > 0 && night.engine.lastSampleDate == nil {
                                Text("아직 움직임 기록을 받지 못했어요. 입면을 못 찾으면 시작 시각으로 알람을 계산해요.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            } else {
                                Text("잠든 시점 확인 중").foregroundStyle(.secondary)
                            }
                        }
                        if let samples = night.rawSamples {
                            Text("움직임 \(samples)개 저장").font(.caption2)
                        }
                        if store.motionWarning { Text("움직임 파일 저장 실패").foregroundStyle(.orange) }
                        if let last = night.lastCheck {
                            Text("마지막 확인 \(shortTime(last)) · \(night.checkCount)회").font(.footnote).foregroundStyle(.secondary)
                        }
                        Button("기록 취소", role: .destructive) { confirmCancel = true }
                    }
                }
            }
            .alert("기록을 취소할까요?", isPresented: $confirmCancel) {
                Button("계속 기록", role: .cancel) {}
                Button("기록 취소", role: .destructive) { NightController.shared.cancelNight() }
            } message: {
                Text("이번 수면의 알람도 취소돼요.")
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(night.phase == .ringing ? "알람" : (night.phase == .recording ? "기록 중" : "잠듦"))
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
