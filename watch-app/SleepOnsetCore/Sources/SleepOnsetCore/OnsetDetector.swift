import Foundation

/// epoch 활동량을 하나씩 받아 '잠' 확률을 계산하고 잠든 시점을 판단한다.
///
/// - 특징 4개 (모두 지난 데이터만): 최근 5분 평균 움직임, 최근 15분 평균 움직임,
///   최근 10분 최대 움직임, 최근 10분 중 정지 비율. 움직임 = log1p(활동량), 무효 epoch 은 0.
/// - 로지스틱 회귀로 p(잠)
/// - 시작 후 warmupEpochs(5분) 가 지난 뒤, p >= 0.5 인 유효 epoch 이 6개(3분) 연속이면
///   그 연속의 첫 epoch 을 잠든 시점으로 (소급). 무효 epoch 은 연속을 끊는다.
public struct OnsetDetector: Codable, Equatable {
    /// 최근 30 epoch 의 움직임
    private var recent: [Double] = []
    private var run = 0
    /// 지금까지 받은 epoch 수
    public private(set) var epochCount = 0
    /// 잠든 epoch 번호 (0 = 시작 직후 30초)
    public private(set) var onsetEpoch: Int?
    /// 잠든 것으로 확정한 epoch 번호
    public private(set) var confirmedEpoch: Int?
    /// epoch 별 p(잠) (아침 화면 그래프용)
    public private(set) var probabilities: [Double] = []

    public init() {}

    public static func probability(features x: [Double]) -> Double {
        var s = ModelParameters.intercept
        for i in 0..<4 {
            s += ModelParameters.coefficients[i] * (x[i] - ModelParameters.featureMean[i]) / ModelParameters.featureScale[i]
        }
        return 1.0 / (1.0 + exp(-s))
    }

    @discardableResult
    public mutating func push(_ epoch: EpochActivity) -> Double {
        let la = epoch.valid ? log1p(epoch.activity) : 0.0
        recent.append(la)
        if recent.count > 30 { recent.removeFirst() }
        let last10 = recent.suffix(10)
        let last20 = recent.suffix(20)
        // 한 식으로 묶으면 일부 Swift 버전이 타입 추론을 끝내지 못해 나눠 계산한다
        let mean5: Double = last10.reduce(0.0, +) / Double(last10.count)
        let mean15: Double = recent.reduce(0.0, +) / Double(recent.count)
        let max10: Double = last20.max() ?? 0.0
        let stillCount: Int = last20.filter { (v: Double) -> Bool in v < ModelParameters.stillThreshold }.count
        let still10: Double = Double(stillCount) / Double(last20.count)
        let features: [Double] = [mean5, mean15, max10, still10]
        let p = Self.probability(features: features)
        probabilities.append(p)
        let i = epochCount
        epochCount += 1
        if onsetEpoch == nil {
            if i >= ModelParameters.warmupEpochs && p >= ModelParameters.probabilityThreshold && epoch.valid {
                run += 1
            } else {
                run = 0
            }
            if run >= ModelParameters.consecutiveEpochs {
                onsetEpoch = i - ModelParameters.consecutiveEpochs + 1
                confirmedEpoch = i
            }
        }
        return p
    }
}
