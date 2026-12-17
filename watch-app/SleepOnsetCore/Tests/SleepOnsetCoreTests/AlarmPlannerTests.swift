import Foundation
import XCTest
@testable import SleepOnsetCore

final class AlarmPlannerTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_700_000_000)
    let n: TimeInterval = 6 * 3600

    func testDefaultWindowCoversTypicalLatency() {
        let plan = AlarmPlanner.plan(start: start, sleepDuration: n, latestWake: nil, latencyHistory: [])
        // 기본 예상 22분 → 창은 시작+N+7분 ~ +37분
        XCTAssertEqual(plan.windowStart, start.addingTimeInterval(n + 7 * 60))
        let d = AlarmPlanner.decide(plan: plan, onset: start.addingTimeInterval(22 * 60))
        XCTAssertEqual(d.reason, .onTarget)
        XCTAssertEqual(d.ringAt, start.addingTimeInterval(n + 22 * 60))
    }

    func testOnsetTooLateRingsBeforeWindowEnds() {
        let plan = AlarmPlanner.plan(start: start, sleepDuration: n, latestWake: nil, latencyHistory: [])
        let d = AlarmPlanner.decide(plan: plan, onset: start.addingTimeInterval(60 * 60))
        XCTAssertEqual(d.reason, .clampedToWindowEnd)
        XCTAssertEqual(d.ringAt, plan.windowEnd.addingTimeInterval(-AlarmPlanner.endMargin))
    }

    func testOnsetTooEarlyRingsAtWindowStart() {
        let plan = AlarmPlanner.plan(start: start, sleepDuration: n, latestWake: nil, latencyHistory: [])
        let d = AlarmPlanner.decide(plan: plan, onset: start.addingTimeInterval(60))
        XCTAssertEqual(d.reason, .clampedToWindowStart)
        XCTAssertEqual(d.ringAt, plan.windowStart)
    }

    func testNoOnsetFallsBackToStartPlusN() {
        let plan = AlarmPlanner.plan(start: start, sleepDuration: n, latestWake: nil, latencyHistory: [0, 0, 0])
        XCTAssertEqual(plan.windowStart, start.addingTimeInterval(n))
        let d = AlarmPlanner.decide(plan: plan, onset: nil)
        XCTAssertEqual(d.reason, .noOnsetFallback)
        XCTAssertEqual(d.ringAt, start.addingTimeInterval(n))
    }

    func testLatestWakeAlwaysWins() {
        let latest = start.addingTimeInterval(n)  // 시작 + N 에 반드시 일어나야 함
        let plan = AlarmPlanner.plan(start: start, sleepDuration: n, latestWake: latest, latencyHistory: [])
        XCTAssertEqual(plan.windowEnd, latest)
        let d = AlarmPlanner.decide(plan: plan, onset: start.addingTimeInterval(20 * 60))
        XCTAssertLessThanOrEqual(d.ringAt, latest)
    }

    func testHistoryMovesWindow() {
        let hist: [TimeInterval] = [40, 45, 50, 42, 44].map { $0 * 60 }
        XCTAssertEqual(AlarmPlanner.expectedLatency(history: hist), 44 * 60)
        let plan = AlarmPlanner.plan(start: start, sleepDuration: n, latestWake: nil, latencyHistory: hist)
        XCTAssertEqual(plan.windowStart, start.addingTimeInterval(n + 29 * 60))
    }
}

extension AlarmPlannerTests {
    func testMissingSamplesUseFirstAvailableTime() {
        let p = AlarmPlanner.plan(start: start, sleepDuration: n, latestWake: nil, latencyHistory: [])
        XCTAssertEqual(AlarmPlanner.decide(plan: p, onset: nil).ringAt, p.windowStart)
    }

    func testLatestWakeReason() {
        let end = start.addingTimeInterval(n)
        let p = AlarmPlanner.plan(start: start, sleepDuration: n, latestWake: end, latencyHistory: [])
        let d = AlarmPlanner.decide(plan: p, onset: start.addingTimeInterval(600))
        XCTAssertEqual(d.reason, .latestWake)
        XCTAssertEqual(d.ringAt, end.addingTimeInterval(-60))
    }

    func testMidnightCorrection() {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        let midnight = Date(timeIntervalSince1970: 86400)
        let selected = Date(timeIntervalSince1970: 600)
        let t = AlarmPlanner.correctedTime(selected, from: midnight.addingTimeInterval(-1200),
            through: midnight.addingTimeInterval(n), calendar: c)
        XCTAssertEqual(t, midnight.addingTimeInterval(600))
    }

    func testOutsideNightRejected() {
        XCTAssertEqual(AlarmPlanner.correctedTime(start.addingTimeInterval(-600), from: start,
            through: start.addingTimeInterval(n)), nil)
    }
}
