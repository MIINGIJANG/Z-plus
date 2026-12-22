import Foundation
import XCTest
@testable import SleepOnsetCore

final class PersonalizationTests: XCTestCase {
    let zero = Date(timeIntervalSince1970: 1700000000)
    func date(_ minutes: Double) -> Date { zero.addingTimeInterval(minutes * 60) }
    func data(_ errors: [Double]) -> [Personalization.Pair] {
        errors.enumerated().map { i, e in
            let t = Double(i) * 1440
            return Personalization.Pair(start: date(t), end: date(t+480), raw: date(t+30),
                reference: date(t+30+e), valid: 60, count: 62, duration: 25200)!
        }
    }

    func testColdStartAndDuplicates() {
        let samples = data(Array(repeating: -7, count: 8))
        let profile = Personalization.Profile(samples + samples)
        XCTAssertEqual(profile.pairs.count, 8)
        XCTAssertEqual(profile.offset, 0)
    }
    func testLearnsEarlyAndLateWithBound() {
        XCTAssertEqual(Personalization.Profile(data(Array(repeating: -7, count: 9))).offset, -420)
        XCTAssertEqual(Personalization.Profile(data(Array(repeating: 17, count: 9))).offset, 600)
    }
    func testRejectsWorseForecasts() {
        let profile = Personalization.Profile(data([9,9,9,9,9,-4,-4,-4,-4]))
        XCTAssertEqual(profile.offset, 0)
        XCTAssertEqual(profile.rawMAE, 240)
        XCTAssertEqual(profile.trialMAE, 780)
    }
    func testTwentyMinuteProtection() {
        XCTAssertEqual(Personalization.Profile(data([10,10,10,10,10,10,10,10,-15])).offset, 0)
    }
    func testEligibility() {
        func eligible(_ shift: Double, _ valid: Int, _ seconds: Double) -> Bool {
            Personalization.Pair(start: zero, end: date(360), raw: date(20), reference: date(20+shift),
                valid: valid, count: 30, duration: seconds) != nil
        }
        XCTAssertEqual(eligible(0, 26, 3600), false)
        XCTAssertEqual(eligible(31, 30, 3600), false)
        XCTAssertEqual(eligible(-25, 30, 3600), false)
        XCTAssertEqual(eligible(0, 30, 180), false)
        XCTAssertEqual(eligible(0, 27, 3600), true)
    }
    func testSleepOverlapAndGaps() {
        func match(_ spans: [SleepSpan]) -> Date? {
            Personalization.firstSleep(spans, start: zero, end: date(400))
        }
        let a = SleepSpan(date(10), date(30))
        XCTAssertEqual(match([a,a]),nil)
        XCTAssertEqual(match([a,SleepSpan(date(125),date(200))]),nil)
        XCTAssertEqual(match([SleepSpan(date(35),date(50)),a]),date(10))
        XCTAssertEqual(match([SleepSpan(date(-10),date(70))]),nil)
        XCTAssertEqual(match([SleepSpan(date(380),date(420))]),nil)
    }
    func testAdjustedCannotChangeFallbackOrExceedBounds() {
        func adjust(_ t:Date?,_ offset:Double)->Date? {
            Personalization.adjusted(raw:t,start:zero,observedUntil:date(12),offset:offset)
        }
        XCTAssertEqual(adjust(nil,120),nil)
        XCTAssertEqual(adjust(date(6),-600),zero)
        XCTAssertEqual(adjust(date(10),600),date(12))
    }
    func testBlockFormatAndDuplicates() {
        var b = MotionBlock()
        for s in [0.5,0.5,0.4,0.6] { b.append(seconds:s,x:1,y:2,z:3) }
        XCTAssertEqual(b.data.count,40)
        XCTAssertEqual(b.data.withUnsafeBytes { $0.loadUnaligned(as: Double.self) },0.5)
        XCTAssertEqual(b.data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 16, as: Float.self) },3)
    }
    func testMotionHistoryMigration() throws {
        var engine = NightEngine(startDate: zero)
        for i in 0...62 { engine.ingest(date:zero.addingTimeInterval(Double(i)), x:0,y:0,z:1) }
        XCTAssertEqual(engine.motion?.count,2)
        let encoded = try JSONEncoder().encode(engine)
        let saved = try JSONDecoder().decode(NightEngine.self,from:encoded)
        XCTAssertEqual(saved, engine)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String:Any])
        json.removeValue(forKey:"motion")
        let old = try JSONDecoder().decode(NightEngine.self,from:JSONSerialization.data(withJSONObject:json))
        XCTAssertEqual(old.motion,nil)
    }
}
