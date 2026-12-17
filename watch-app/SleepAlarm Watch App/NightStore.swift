import Foundation
import Combine
import SleepOnsetCore
import WidgetKit

/// 하룻밤 기록과 지난 기록을 파일(JSON)로 저장한다.
/// 백그라운드에서 깨어날 때마다 읽고, 바꾸고, 다시 저장한다.
@MainActor
final class NightStore: ObservableObject {
    static let shared = NightStore()

    /// 컴플리케이션과 나눠 쓰는 저장소. App Group ID 는 Xcode 에서 만든 것으로 바꿀 것.
    static let appGroup = "group.com.example.sleepalarm"

    enum Phase: String, Codable {
        case recording   // 기록 중, 아직 잠든 시점 모름
        case asleep      // 잠든 시점 찾음, 알람 기다림
        case ringing     // 울리는 중
        case finished    // 끝남 (아침 화면)
    }

    struct Night: Codable {
        var plan: AlarmPlanner.Plan
        var engine: NightEngine
        var phase: Phase
        var decision: AlarmPlanner.Decision?
        var rangAt: Date?
        /// 사용자가 아침에 고친 잠든 시각
        var correctedOnset: Date?
        /// 다음 날 건강 앱 수면 기록의 잠든 시각 (개인 보정 자리)
        var healthKitOnset: Date?
        var lastCheck: Date?
        var checkCount = 0
    }

    struct History: Codable {
        /// 지난밤들의 '시작 → 잠든 시각' 간격(초). 고친 값이 있으면 고친 값.
        var latencies: [TimeInterval] = []
        var nights: [Night] = []
    }

    @Published private(set) var current: Night?
    @Published private(set) var history = History()

    private let fileURL: URL
    private let historyURL: URL

    private init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("night.json")
        historyURL = dir.appendingPathComponent("history.json")
        reload()
    }

    func reload() {
        let dec = JSONDecoder()
        current = (try? Data(contentsOf: fileURL)).flatMap { try? dec.decode(Night.self, from: $0) }
        history = (try? Data(contentsOf: historyURL)).flatMap { try? dec.decode(History.self, from: $0) } ?? History()
    }

    @discardableResult
    func save(_ night: Night?) -> Bool {
        do {
            if let night {
                try JSONEncoder().encode(night).write(to: fileURL, options: .atomic)
            } else if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
        } catch {
            // 진행 중인 알람은 저장 실패 시에도 메모리에서 유지한다.
            if current != nil { current = night }
            storageError = "기록 저장 실패. 기본 시계 알람도 설정해 주세요."
            return false
        }
        current = night
        storageError = nil
        publishForComplication()
        return true
    }

    @Published private(set) var storageError: String?

    /// 앱이 꺼져서 세션 종료를 못 받은 밤은 창이 끝나고 10분 뒤 끝난 것으로 본다
    func closeStaleNight() {
        guard var night = current, night.phase != .finished,
              Date() > night.plan.windowEnd.addingTimeInterval(10 * 60) else { return }
        night.phase = .finished
        save(night)
    }

    /// 아침에 '확인' 을 누르면 지난 기록으로 옮긴다.
    func archiveCurrent() {
        guard let night = current else { return }
        if night.plan.sleepDuration < 3600 { save(nil); return }
        var history = self.history
        let onset = night.correctedOnset ?? night.healthKitOnset ?? night.engine.onsetDate
        if let onset, onset >= night.plan.start, onset <= (night.rangAt ?? night.plan.windowEnd) {
            history.latencies.append(onset.timeIntervalSince(night.plan.start))
        }
        history.nights.append(night)
        if history.nights.count > 30 { history.nights.removeFirst(history.nights.count - 30) }
        history.latencies = Array(history.latencies.suffix(14))
        do {
            try JSONEncoder().encode(history).write(to: historyURL, options: .atomic)
            self.history = history
        } catch {
            storageError = "기록을 저장하지 못했어요. 다시 시도해 주세요."
            return
        }
        save(nil)
    }

    private func publishForComplication() {
        let d = UserDefaults(suiteName: Self.appGroup)
        d?.set(current?.phase.rawValue, forKey: "phase")
        d?.set(current?.engine.onsetDate, forKey: "onset")
        d?.set(current?.decision?.ringAt ?? current?.plan.windowStart, forKey: "alarm")
        WidgetCenter.shared.reloadAllTimelines()
    }
}
