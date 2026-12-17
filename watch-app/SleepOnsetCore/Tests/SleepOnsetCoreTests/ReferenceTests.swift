import Foundation
import XCTest
@testable import SleepOnsetCore

/// 파이썬 원본(tools/reference_stream.py, tools/pipeline.py)과 같은 결과인지 확인.
/// 기대값은 tools/gen_swift.py 가 만든 Fixtures/*.json.
final class ReferenceTests: XCTestCase {

    private func fixture(_ name: String) throws -> Any {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url))
    }

    /// gen_swift.py 의 synthetic_samples() 와 같은 식
    static func syntheticSamples() -> [[Double]] {
        var out: [[Double]] = []
        let n = 40 * 60 * 50
        for i in 0..<n {
            let t = Double(i) * 0.02 + Double((i * 7919) % 13) * 0.0003
            if t >= 18 * 60 && t < 18 * 60 + 20 { continue }
            let m = 12.0 * 60
            var x: Double, y: Double, z: Double
            if t < m {
                let amp = 0.35 * (1.0 - t / m) + 0.05
                x = amp * sin(2 * Double.pi * 1.3 * t) + 0.1 * sin(2 * Double.pi * 0.7 * t)
                y = -0.6 + amp * sin(2 * Double.pi * 2.1 * t + 1.0)
                z = -0.8 + 0.5 * amp * sin(2 * Double.pi * 0.4 * t)
            } else {
                let tw = (t >= 25 * 60 && t < 25 * 60 + 6) ? 0.4 * sin(2 * Double.pi * 1.5 * t) : 0.0
                x = 0.002 * sin(2 * Double.pi * 7.0 * t) + tw
                y = -0.6 + 0.002 * sin(2 * Double.pi * 5.0 * t)
                z = -0.8 + 0.001 * sin(2 * Double.pi * 3.0 * t)
            }
            out.append([t, x, y, z])
            if i == 1000 { out.append([t, x + 1.0, y, z]) }
        }
        return out
    }

    func testSyntheticNightMatchesPython() throws {
        let fx = try XCTUnwrap(fixture("synthetic_night") as? [String: Any])
        let expEpochs = try XCTUnwrap(fx["epochs"] as? [[Any]])
        let expProbs = try XCTUnwrap(fx["probs"] as? [Double])

        var counter = ActivityCounter()
        var detector = OnsetDetector()
        var epochs: [EpochActivity] = []
        for s in Self.syntheticSamples() {
            for e in counter.feed(t: s[0], x: s[1], y: s[2], z: s[3]) {
                epochs.append(e)
                detector.push(e)
            }
        }
        XCTAssertEqual(epochs.count, expEpochs.count)
        for (i, e) in epochs.enumerated() {
            let a = try XCTUnwrap(expEpochs[i][0] as? Double)
            let v = try XCTUnwrap(expEpochs[i][1] as? Bool)
            XCTAssertEqual(e.activity, a, accuracy: 1e-6 * max(1, abs(a)), "epoch \(i)")
            XCTAssertEqual(e.valid, v, "epoch \(i)")
        }
        for (i, p) in detector.probabilities.enumerated() {
            XCTAssertEqual(p, expProbs[i], accuracy: 1e-6, "prob \(i)")
        }
        XCTAssertEqual(detector.onsetEpoch, fx["onset"] as? Int)
        XCTAssertEqual(detector.confirmedEpoch, fx["confirmed"] as? Int)
    }

    /// 실제 피험자 3명의 epoch 활동량 → 확률·잠든 시점
    func testRealSubjectsMatchPython() throws {
        let subjects = try XCTUnwrap(fixture("real_epochs") as? [[String: Any]])
        XCTAssertEqual(subjects.count, 3)
        for s in subjects {
            let acts = try XCTUnwrap(s["activity"] as? [Double])
            let valid = try XCTUnwrap(s["valid"] as? [Bool])
            let probs = try XCTUnwrap(s["probs"] as? [Double])
            var d = OnsetDetector()
            for i in 0..<acts.count { d.push(EpochActivity(activity: acts[i], valid: valid[i])) }
            for i in 0..<probs.count {
                XCTAssertEqual(d.probabilities[i], probs[i], accuracy: 1e-9)
            }
            XCTAssertEqual(d.onsetEpoch, s["onset"] as? Int, "\(s["subject"] ?? "")")
            XCTAssertEqual(d.confirmedEpoch, s["confirmed"] as? Int)
        }
    }

    /// 조각으로 나눠 넣고 중간마다 JSON 으로 저장·복원해도 결과가 같아야 한다 (밤중 15분 확인 흉내)
    func testSaveRestoreBetweenChunks() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let samples = Self.syntheticSamples()
        var whole = NightEngine(startDate: start)
        for s in samples { whole.ingest(date: start.addingTimeInterval(s[0]), x: s[1], y: s[2], z: s[3]) }

        var engine = NightEngine(startDate: start)
        var i = 0
        let sizes = [700, 45_000, 3, 20_001, 9_999]
        var k = 0
        while i < samples.count {
            let j = min(samples.count, i + sizes[k % sizes.count]); k += 1
            for s in samples[i..<j] { engine.ingest(date: start.addingTimeInterval(s[0]), x: s[1], y: s[2], z: s[3]) }
            let data = try JSONEncoder().encode(engine)
            engine = try JSONDecoder().decode(NightEngine.self, from: data)
            i = j
        }
        XCTAssertEqual(engine.detector.onsetEpoch, whole.detector.onsetEpoch)
        XCTAssertEqual(engine.detector.probabilities.count, whole.detector.probabilities.count)
        XCTAssertNotNil(engine.onsetDate)
    }
}
