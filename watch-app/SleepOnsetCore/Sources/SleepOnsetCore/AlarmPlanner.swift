import Foundation

/// 알람을 언제 울릴지 정하는 순수 로직 (WatchKit 없음).
///
/// 애플 제약(설계 문서 참고): 스마트 알람 세션은 앱이 화면에 떠 있을 때만 예약·취소할 수 있고,
/// 한 번에 하나, 시작 후 30분 동안만 돌며, 그 안에 반드시 알람을 울려야 한다.
/// 그래서 밤중에 '잠든 시각 + N시간'으로 다시 예약할 수 없다.
/// 대신 시작할 때 30분 창을 '잠드는 데 걸릴 시간'을 예상해서 잡고, 창 안에서 정확한 시각에 울린다.
public enum AlarmPlanner {
    public static let windowLength: TimeInterval = 30 * 60
    /// 창이 끝나기 이만큼 전에는 무조건 울린다 (세션 만료 전에 울려야 함)
    public static let endMargin: TimeInterval = 60
    /// '시작 → 감지된 잠든 시각' 기본값 (과거 기록이 없을 때). 실험실 31명 감지 기준 중앙값 22.5분.
    /// 이 값이면 창이 [시작 + N + 7분, + 37분] 이 되어 실험실 31명 중 29명이 창 안에 들어온다 (나머지 2명은 0.5분·4분 일찍 울림).
    public static let defaultLatency: TimeInterval = 22 * 60

    public struct Plan: Codable, Equatable {
        public var start: Date
        public var sleepDuration: TimeInterval
        public var latestWake: Date?
        public var windowStart: Date
        public var windowEnd: Date { windowStart.addingTimeInterval(AlarmPlanner.windowLength) }
    }

    public static func cutoff(_ plan: Plan) -> Date {
        let end = plan.windowEnd.addingTimeInterval(-endMargin)
        return min(end, plan.latestWake ?? end)
    }

    // 사용자가 고른 시·분을 해당 밤 안에서 해석한다.
    public static func correctedTime(_ selected: Date, from start: Date, through end: Date,
                                     calendar: Calendar = .current) -> Date? {
        let parts = calendar.dateComponents([.hour, .minute], from: selected)
        if calendar.dateComponents([.hour, .minute], from: start) == parts {
            return start <= end ? start : nil
        }
        guard let t = calendar.nextDate(after: start, matching: parts, matchingPolicy: .strict),
              t <= end else { return nil }
        return t
    }

    public enum Reason: String, Codable {
        /// 잠든 시각 + N시간에 정확히
        case onTarget
        /// 목표가 창보다 일러서 창 시작에 (조금 늦게)
        case clampedToWindowStart
        /// 목표가 창보다 늦어서 창 끝에 (조금 일찍)
        case clampedToWindowEnd
        /// 최대 기상 시각에 걸려서
        case latestWake
        /// 잠든 시각을 못 찾아서 시작 + N시간 기준
        case noOnsetFallback
    }

    public struct Decision: Codable, Equatable {
        public var ringAt: Date
        public var target: Date
        public var reason: Reason
    }

    /// 지난밤들의 '시작 → 잠든 시각' 간격으로 이번 창 위치를 정한다.
    /// 창은 [시작 + N + 예상간격 - 15분, +30분]. 예상간격이 15분보다 짧으면 [시작 + N, +30분].
    public static func expectedLatency(history: [TimeInterval]) -> TimeInterval {
        let recent = history.suffix(14).sorted()
        guard !recent.isEmpty else { return defaultLatency }
        let mid = recent.count / 2
        let median = recent.count % 2 == 1 ? recent[mid] : (recent[mid - 1] + recent[mid]) / 2
        return min(max(median, 0), 90 * 60)
    }

    public static func plan(start: Date, sleepDuration: TimeInterval, latestWake: Date?,
                            latencyHistory: [TimeInterval]) -> Plan {
        let latency = expectedLatency(history: latencyHistory)
        var windowStart = start.addingTimeInterval(sleepDuration + max(0, latency - windowLength / 2))
        if let latest = latestWake, windowStart.addingTimeInterval(windowLength) > latest {
            windowStart = latest.addingTimeInterval(-windowLength)
        }
        // 창은 시작보다 앞설 수 없다 (N이 아주 짧거나 최대 기상 시각이 가까울 때)
        windowStart = max(windowStart, start.addingTimeInterval(60))
        return Plan(start: start, sleepDuration: sleepDuration, latestWake: latestWake, windowStart: windowStart)
    }

    /// 창 안에서 언제 울릴지. onset 이 nil 이면 시작 + N시간 기준.
    public static func decide(plan: Plan, onset: Date?) -> Decision {
        let target = (onset ?? plan.start).addingTimeInterval(plan.sleepDuration)
        var ringAt = target
        var reason: Reason = onset == nil ? .noOnsetFallback : .onTarget
        let lastMoment = plan.windowEnd.addingTimeInterval(-endMargin)
        if ringAt < plan.windowStart {
            ringAt = plan.windowStart
            if onset != nil { reason = .clampedToWindowStart }
        }
        if ringAt > lastMoment {
            ringAt = lastMoment
            reason = plan.latestWake == plan.windowEnd ? .latestWake : .clampedToWindowEnd
        }
        if let latest = plan.latestWake, ringAt > latest {
            ringAt = latest
            reason = .latestWake
        }
        return Decision(ringAt: ringAt, target: target, reason: reason)
    }
}
