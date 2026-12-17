import CoreMotion
import Foundation
import SleepOnsetCore

/// CMSensorDataList 를 for-in 으로 돌릴 수 있게 (Xcode 16 / Swift 6 기준)
extension CMSensorDataList: @retroactive Sequence {
    public func makeIterator() -> NSFastEnumerationIterator {
        NSFastEnumerationIterator(self)
    }
}

/// CMSensorRecorder 래퍼.
/// 애플 문서: 50 Hz, 한 번에 최대 12시간 기록, 데이터 보존 3일, 조회 범위 12시간 이하, 새 샘플은 최대 3분 늦게 보임.
enum SensorRecording {
    static let maxDuration: TimeInterval = 12 * 3600

    static var isAvailable: Bool { CMSensorRecorder.isAccelerometerRecordingAvailable() }
    static var authorization: CMAuthorizationStatus { CMSensorRecorder.authorizationStatus() }

    /// 지금부터 duration 동안 기록 (앱이 꺼져도 계속됨). 12시간을 넘으면 12시간으로 자른다.
    static func start(duration: TimeInterval) {
        CMSensorRecorder().recordAccelerometer(forDuration: min(duration, maxDuration))
    }

    /// 마지막으로 넣은 샘플 이후의 샘플을 engine 에 넣는다. 15분 조각으로 나눠 읽고, deadline 이 지나면 멈춘다.
    /// 반환: 넣은 샘플 수
    @discardableResult
    static func feed(_ engine: inout NightEngine, until end: Date, deadline: Date) -> Int {
        let recorder = CMSensorRecorder()
        var from = engine.lastSampleDate ?? engine.startDate
        var count = 0
        while from < end && Date() < deadline {
            let to = min(end, from.addingTimeInterval(15 * 60))
            if let list = recorder.accelerometerData(from: from, to: to) {
                for item in list {
                    if count % 256 == 0 && Date() >= deadline { return count }
                    guard let s = item as? CMRecordedAccelerometerData else { continue }
                    engine.ingest(date: s.startDate, x: s.acceleration.x, y: s.acceleration.y, z: s.acceleration.z)
                    count += 1
                    if engine.onsetDate != nil { return count }
                }
            }
            from = to
        }
        // 최대 3분 늦게 올라오는 끝부분은 다음 확인 때 lastSampleDate 부터 다시 읽힌다
        // (이미 넣은 샘플보다 이르거나 같은 시각은 엔진이 무시하므로 겹쳐 읽어도 된다)
        return count
    }
}
