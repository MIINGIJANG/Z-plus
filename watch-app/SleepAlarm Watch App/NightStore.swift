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
        var appliedOffset: Double?
        var predictedOnset: Date?
        var rawSamples: Int?
        var emptyBlocks: Int?
        var archivedSeconds: Int?
        var rawComplete: Bool?
        var reference: Date? { correctedOnset ?? healthKitOnset }
        var estimate: Date? { predictedOnset ?? engine.onsetDate }
        var captureEnd: Date { min(rangAt ?? plan.windowEnd, plan.windowEnd) }
        var pair: Personalization.Pair? {
            guard phase == .finished, let rangAt, let motion = engine.motion else { return nil }
            return Personalization.Pair(start: plan.start, end: rangAt, raw: engine.onsetDate,
                reference: reference, valid: motion.filter { $0.valid }.count,
                count: motion.count, duration: plan.sleepDuration)
        }
        mutating func decide(at date: Date) {
            if predictedOnset == nil, let raw = engine.onsetDate {
                let frames = engine.motion ?? []
                let reliable = frames.count >= 16 && frames.filter { $0.valid }.count * 10 >= frames.count * 9
                predictedOnset = Personalization.adjusted(raw: raw, start: plan.start,
                    observedUntil: date, offset: reliable ? (appliedOffset ?? 0) : 0)
            }
            decision = AlarmPlanner.decide(plan: plan, onset: estimate)
        }
    }

    struct History: Codable {
        /// 지난밤들의 '시작 → 잠든 시각' 간격(초). 고친 값이 있으면 고친 값.
        var latencies: [TimeInterval] = []
        var nights: [Night] = []
    }

    @Published private(set) var current: Night?
    @Published private(set) var history = History()

    @Published var healthStatus = "건강 앱 수면 읽기 연결 필요"
    @Published var deliveryWarning = false
    @Published var motionWarning = false
    private var capturing = false

    var finished: [Night] {
        var records = history.nights
        if let current, current.phase == .finished {
            records.removeAll { $0.plan.start == current.plan.start }
            records.append(current)
        }
        return records.filter { $0.plan.sleepDuration >= 3600 && $0.rangAt != nil }
    }

    var recentFinished: [Night] {
        finished.filter { Date().timeIntervalSince($0.plan.start) < 7*86400 }
    }

    var profile: Personalization.Profile {
        Personalization.Profile(finished.compactMap { $0.pair })
    }

    private let fileURL: URL
    private let historyURL: URL

    private init() {
        var dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var settings = URLResourceValues()
        settings.isExcludedFromBackup = true
        try? dir.setResourceValues(settings)
        fileURL = dir.appendingPathComponent("night.json")
        historyURL = dir.appendingPathComponent("history.json")
        reload()
        if SleepHealthComparer.shared.enabled { healthStatus = "자동 비교 대기 · 수면 읽기 권한 필요" }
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
                try JSONEncoder().encode(night).write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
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

    private func commit(_ nights: [Night]) -> Bool {
        let kept = Array(nights.sorted { $0.plan.start < $1.plan.start }.suffix(30))
        let value = History(latencies: Personalization.Profile(kept.compactMap { $0.pair }).latencies, nights: kept)
        do {
            try JSONEncoder().encode(value).write(to: historyURL,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            history = value
            return true
        } catch {
            storageError = "지난 기록 저장 실패 · 다시 시도해 주세요"
            return false
        }
    }

    func archiveCurrent() {
        guard let night = current, night.phase == .finished else { return }
        if night.plan.sleepDuration < 3600 { save(nil); return }
        let others = history.nights.filter { $0.plan.start != night.plan.start }
        if commit(others + [night]) { save(nil) }
        Task { await SleepHealthComparer.shared.sync() }
    }

    func mergeHealth(_ spans: [SleepSpan], requested: Set<Date>) {
        var records = history.nights
        var changed = false
        var matches = 0
        for var night in recentFinished where requested.contains(night.plan.start) {
            guard let end = night.rangAt, let label = Personalization.firstSleep(spans,
                start: night.plan.start, end: end) else { continue }
            matches += 1
            guard label != night.healthKitOnset else { continue }
            night.healthKitOnset = label
            if current?.plan.start == night.plan.start {
                save(night)
            } else if let index = records.firstIndex(where: { $0.plan.start == night.plan.start }) {
                records[index] = night
                changed = true
            }
        }
        if changed { _ = commit(records) }
        healthStatus = matches == 0 ? "비교 대기 · 워치 수면 기록과 읽기 권한을 확인하세요" : "최근 7일 중 \(matches)밤 비교 완료"
    }

    var needsWork: Bool {
        if let n = current, n.phase == .recording || n.phase == .asleep { return n.plan.sleepDuration >= 3600 }
        return recentFinished.contains {
            let age = Date().timeIntervalSince($0.captureEnd)
            return (age < 12*3600 && $0.rawComplete != true)
                || (age < 12*3600 && $0.healthKitOnset == nil && SleepHealthComparer.shared.enabled)
        }
    }

    func capture(budget: Double) async {
        guard !capturing else { return }
        capturing = true
        defer { capturing = false }
        await MotionArchive.shared.prune()
        let active = current.flatMap { $0.phase == .recording || $0.phase == .asleep ? $0 : nil }
        guard let n = active ?? recentFinished.last(where: {
            $0.rawComplete != true && Date().timeIntervalSince($0.plan.start) < 72*3600
        }), n.plan.sleepDuration >= 3600, current?.phase != .ringing else { return }
        let start = n.plan.start
        do {
            let r = try await MotionArchive.shared.collect(start: start, end: n.captureEnd, budget: budget)
            func update(_ value: inout Night) {
                value.rawSamples = r.samples
                value.emptyBlocks = r.empty
                value.archivedSeconds = r.seconds
                value.rawComplete = r.seconds >= Int(value.captureEnd.timeIntervalSince(start))
            }
            if var live = current, live.plan.start == start {
                update(&live)
                save(live)
            } else if let index = history.nights.firstIndex(where: { $0.plan.start == start }) {
                var records = history.nights
                update(&records[index])
                _ = commit(records)
            } else {
                await MotionArchive.shared.remove(start)
            }
            motionWarning = false
        } catch {
            motionWarning = true
        }
    }

    func maintain(budget: Double) async {
        closeStaleNight()
        await SleepHealthComparer.shared.sync()
        await capture(budget: budget)
        if needsWork { NightController.shared.scheduleNextRefresh() }
    }

    private func publishForComplication() {
        let d = UserDefaults(suiteName: Self.appGroup)
        d?.set(current?.phase.rawValue, forKey: "phase")
        d?.set(current?.estimate, forKey: "onset")
        d?.set(current?.decision?.ringAt ?? current?.plan.windowStart, forKey: "alarm")
        WidgetCenter.shared.reloadAllTimelines()
    }
}
