import Foundation
import Combine
import SleepOnsetCore
import WatchKit

/// 밤 전체 흐름: 시작, 15분마다 확인, 스마트 알람 세션 처리.
///
/// 시작 (앱이 화면에 떠 있을 때만 가능한 일을 여기서 모두 한다)
///   1. 가속도 백그라운드 기록 시작 (CMSensorRecorder)
///   2. 30분 알람 창을 예약 (WKExtendedRuntimeSession.start(at:))  ← 밤중에는 다시 예약할 수 없음
///   3. 첫 백그라운드 새로고침 예약 (15분 뒤)
/// 밤중 (백그라운드 새로고침, 1회 CPU 4초 이내)
///   - 새 샘플을 읽어 잠든 시점 판단, 감지 후에는 원시 기록만 보관
/// 알람 창 (세션이 도는 30분, 앱은 백그라운드에서 계속 실행됨)
///   - 남은 데이터를 마저 계산하고 '잠든 시각 + N시간' 을 창 안에서 맞춰 울림
@MainActor
final class NightController: NSObject, ObservableObject {
    static let shared = NightController()

    private let store = NightStore.shared
    private var session: WKExtendedRuntimeSession?
    private var tickTimer: Timer?
    private let refreshInterval: TimeInterval = 15 * 60

    // MARK: - 시작 / 취소 (앱이 화면에 떠 있을 때)

    enum StartError: Error { case recorderUnavailable, motionDenied, saveFailed, tooSoon }

    func startNight(sleepDuration: TimeInterval, latestWake: Date?) throws {
        guard SensorRecording.isAvailable else { throw StartError.recorderUnavailable }
        if SensorRecording.authorization == .denied || SensorRecording.authorization == .restricted {
            throw StartError.motionDenied
        }
        let now = Date()
        if let latestWake, latestWake.timeIntervalSince(now) <= 60 { throw StartError.tooSoon }
        let profile = store.profile
        let plan = AlarmPlanner.plan(start: now, sleepDuration: sleepDuration, latestWake: latestWake,
                                     latencyHistory: sleepDuration >= 3600 ? profile.latencies : [])
        guard store.save(NightStore.Night(plan: plan, engine: NightEngine(startDate: now), phase: .recording, appliedOffset: sleepDuration >= 3600 ? profile.offset : 0))
            else { throw StartError.saveFailed }
        // 창이 끝날 때까지 기록 (12시간 한도)
        SensorRecording.start(duration: plan.windowEnd.timeIntervalSince(now) + 10 * 60)

        let s = WKExtendedRuntimeSession()
        s.delegate = self
        session = s
        s.start(at: plan.windowStart)

        scheduleNextRefresh()
    }

    func cancelNight() {
        // 예약된 세션은 앱이 화면에 떠 있을 때만 취소 가능.
        // 앱이 그 사이 종료됐다가 다시 켜졌으면 session 참조가 없어 취소 못 함 → 세션이 시작될 때 처리
        tickTimer?.invalidate()
        session?.invalidate()
        session = nil
        if let start = store.current?.plan.start {
            Task { await MotionArchive.shared.remove(start) }
        }
        store.save(nil)
    }

    // MARK: - 밤중 확인 (백그라운드 새로고침)

    func scheduleNextRefresh() {
        WKApplication.shared().scheduleBackgroundRefresh(
            withPreferredDate: Date().addingTimeInterval(refreshInterval), userInfo: nil
        ) { error in
            if let error { print("새로고침 예약 실패: \(error)") }
        }
    }

    /// 백그라운드 새로고침에서 호출. 다음 예약을 먼저 하고 계산한다 (애플 권장).
    func handleRefresh() async {
        store.closeStaleNight()
        if store.needsWork { scheduleNextRefresh() }
        checkOnset()
        await store.capture(budget: 0.75)
        if store.current == nil || store.current?.phase == .finished {
            await SleepHealthComparer.shared.sync()
        }
    }

    private func checkOnset() {
        guard var night = store.current, night.phase == .recording else { return }
        guard Date() < night.plan.windowStart.addingTimeInterval(-60) else { return }
        // CPU 4초 / 실제 15초 한도 → 여유 있게 2초에서 멈춤
        SensorRecording.feed(&night.engine, until: Date(), deadline: Date().addingTimeInterval(2))
        night.lastCheck = Date()
        night.checkCount += 1
        if night.engine.onsetDate != nil {
            night.phase = .asleep
            night.decide(at: Date())
        }
        store.save(night)
    }

    // MARK: - 알람 창 (스마트 알람 세션)

    /// 시스템이 예약된 세션 때문에 앱을 깨웠을 때 (AppDelegate 에서 호출). 여기서 delegate 를 꼭 걸어야 한다.
    func adopt(_ s: WKExtendedRuntimeSession) {
        s.delegate = self
        session = s
    }

    private func sessionStarted() {
        guard let night = store.current, night.phase != .finished else {
            session?.invalidate()
            return
        }
        tick()
    }

    private func tick() {
        tickTimer?.invalidate()
        guard let active = session, var night = store.current,
              night.phase != .ringing, night.phase != .finished else { return }
        let now = Date()
        let cutoff = AlarmPlanner.cutoff(night.plan)
        if night.engine.onsetDate == nil && now < cutoff {
            SensorRecording.feed(&night.engine, until: now,
                deadline: min(cutoff, now.addingTimeInterval(2)))
            if night.engine.onsetDate != nil { night.phase = .asleep }
        }
        night.decide(at: Date())
        guard let decision = night.decision else { return }
        if Date() >= min(cutoff, decision.ringAt) {
            ring(night)
            return
        }
        store.save(night)
        let delay = max(0.05, decision.ringAt.timeIntervalSinceNow)
        let sessionID = ObjectIdentifier(active)
        tickTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let current = self?.session, ObjectIdentifier(current) == sessionID else { return }
                self?.tick()
            }
        }
    }

    /// 진동을 점점 세게: 약한 톡 → 방향 신호 → 알림 → 반복 신호, 간격도 점점 짧게
    private func ring(_ updated: NightStore.Night? = nil) {
        guard let session, var night = updated ?? store.current, night.phase != .finished, night.phase != .ringing else { return }
        tickTimer?.invalidate()
        night.phase = .ringing
        night.rangAt = Date()
        store.save(night)
        let steps: [(WKHapticType, TimeInterval)] = [
            (.click, 6), (.click, 6), (.directionUp, 5), (.directionUp, 5),
            (.notification, 4), (.notification, 4), (.retry, 3),
        ]
        var i = 0
        session.notifyUser(hapticType: .click) { next in
            i += 1
            let step = steps[min(i, steps.count - 1)]
            next.pointee = step.0
            return max(2, step.1 - (i > steps.count ? 1 : 0))
        }
    }

    /// 앱이 화면에 떠 있는 상태에서 울리면 앱이 직접 세션을 끝내야 한다 (애플 문서)
    func stopAlarm() {
        session?.invalidate()
    }

    private func sessionEnded() {
        tickTimer?.invalidate()
        session = nil
        guard var night = store.current else { return }
        night.phase = .finished
        store.save(night)
        Task { await store.maintain(budget: 1) }
    }
}

extension NightController: WKExtendedRuntimeSessionDelegate {
    nonisolated func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        Task { @MainActor in guard self.session === extendedRuntimeSession else { return }; self.sessionStarted() }
    }

    /// 세션이 곧 끝남: 아직 안 울렸으면 지금 울린다 (안 울리면 시스템이 경고하고 세션을 끌 수 있음)
    nonisolated func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        Task { @MainActor in guard self.session === extendedRuntimeSession else { return }; self.ring() }
    }

    nonisolated func extendedRuntimeSession(_ extendedRuntimeSession: WKExtendedRuntimeSession,
                                            didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
                                            error: Error?) {
        if let error { print("세션 종료: \(reason.rawValue) \(error)") }
        Task { @MainActor in guard self.session === extendedRuntimeSession else { return }; self.sessionEnded() }
    }
}
