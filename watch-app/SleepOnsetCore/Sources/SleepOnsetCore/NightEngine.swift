import Foundation

/// 하룻밤 계산 상태: 시작 시각 + 활동량 계산기 + 잠든 시점 판단기.
/// 워치 앱은 이 값을 파일로 저장해 두고, 깨어날 때마다 새 샘플을 넣고 다시 저장한다.
public struct NightEngine: Codable, Equatable {
    public let startDate: Date
    public private(set) var counter = ActivityCounter()
    public private(set) var detector = OnsetDetector()

    // Aligned to startDate, one entry every 30 seconds. Nil on legacy records.
    public private(set) var motion: [EpochActivity]? = []

    public init(startDate: Date) {
        self.startDate = startDate
    }

    /// 샘플 하나 (기록 시각, g 단위 가속도)
    public mutating func ingest(date: Date, x: Double, y: Double, z: Double) {
        let t = date.timeIntervalSince(startDate)
        for epoch in counter.feed(t: t, x: x, y: y, z: z) {
            motion?.append(epoch)
            detector.push(epoch)
        }
    }

    /// 다음 조회를 시작할 시각 (마지막으로 넣은 샘플 시각)
    public var lastSampleDate: Date? {
        counter.lastSampleTime.map { startDate.addingTimeInterval($0) }
    }

    /// 잠든 시각 (아직 모르면 nil)
    public var onsetDate: Date? {
        detector.onsetEpoch.map { startDate.addingTimeInterval(Double($0) * ModelParameters.epochSeconds) }
    }

    /// 잠들었다고 확정한 시각 (확정 epoch 이 끝나는 시각)
    public var confirmedDate: Date? {
        detector.confirmedEpoch.map { startDate.addingTimeInterval(Double($0 + 1) * ModelParameters.epochSeconds) }
    }

    /// 계산이 끝난 마지막 시각
    public var processedUntil: Date {
        startDate.addingTimeInterval(Double(detector.epochCount) * ModelParameters.epochSeconds)
    }
}
