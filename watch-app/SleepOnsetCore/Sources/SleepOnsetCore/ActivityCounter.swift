import Foundation

/// 30초 epoch 하나의 움직임 양.
public struct EpochActivity: Codable, Equatable {
    /// 대역통과한 가속도 크기의 합 / 32 (근사 activity count)
    public var activity: Double
    /// 기록이 빈 곳(샘플 간격 5초 초과)이 절반 이하면 true
    public var valid: Bool

    public init(activity: Double, valid: Bool) {
        self.activity = activity
        self.valid = valid
    }
}

/// 가속도 샘플을 하나씩 받아 30초 epoch 활동량을 만든다.
///
/// 학습 코드(tools/pipeline.py)와 같은 계산:
/// 1. 시작 시각(t = 0)부터 32 Hz 격자로 선형 보간
/// 2. 0.25~3 Hz 4차 버터워스 대역통과를 한 방향으로 적용 (첫 값 기준 정상상태에서 시작)
/// 3. 세 축 크기의 합 / 32, 가장 가까운 샘플이 5초 넘게 떨어진 격자점은 0
///
/// 상태 전체가 Codable 이라 백그라운드 새로고침 사이에 저장했다가 이어서 계산할 수 있다.
public struct ActivityCounter: Codable, Equatable {
    public static let sampleRate = 32.0
    public static let gridPointsPerEpoch = 960
    public static let gapSeconds = 5.0

    /// 다음에 만들 격자점 번호 (격자점 시각 = 번호 / 32 초)
    public private(set) var nextGridIndex = 0
    /// 마지막으로 받은 샘플 [t, x, y, z]
    public private(set) var lastSample: [Double]?
    /// 필터 상태 [축][섹션][2]
    private var filterState: [[[Double]]]?
    private var sumMagnitude = 0.0
    private var nonGapCount = 0
    private var countInEpoch = 0

    public init() {}

    /// 마지막으로 받은 샘플 시각 (시작 기준 초)
    public var lastSampleTime: Double? { lastSample?[0] }

    /// 샘플 하나(시작 기준 초, g 단위)를 넣고 이번에 완성된 epoch 들을 돌려준다.
    /// 시작 전 샘플, 이전 샘플보다 늦지 않은 샘플은 무시한다.
    public mutating func feed(t: Double, x: Double, y: Double, z: Double) -> [EpochActivity] {
        var out: [EpochActivity] = []
        if t < 0 { return out }
        guard let prev = lastSample else {
            while true {
                let g = Double(nextGridIndex) / Self.sampleRate
                if g > t { break }
                emitGridPoint([x, y, z], nearestSampleDistance: t - g, into: &out)
            }
            lastSample = [t, x, y, z]
            return out
        }
        let pt = prev[0]
        if t <= pt { return out }
        let cur = [x, y, z]
        while true {
            let g = Double(nextGridIndex) / Self.sampleRate
            if g > t { break }
            var v = [0.0, 0.0, 0.0]
            for a in 0..<3 {
                let c0 = prev[a + 1]
                let c1 = cur[a]
                v[a] = (c1 - c0) / (t - pt) * (g - pt) + c0
            }
            emitGridPoint(v, nearestSampleDistance: min(g - pt, t - g), into: &out)
        }
        lastSample = [t, x, y, z]
        return out
    }

    private mutating func emitGridPoint(_ v: [Double], nearestSampleDistance near: Double, into out: inout [EpochActivity]) {
        let sos = ModelParameters.sos
        if filterState == nil {
            let zi = ModelParameters.sosInitialState
            filterState = (0..<3).map { a in
                (0..<sos.count).map { s in [zi[s][0] * v[a], zi[s][1] * v[a]] }
            }
        }
        var f = [0.0, 0.0, 0.0]
        for a in 0..<3 {
            var x = v[a]
            for s in 0..<sos.count {
                let c = sos[s]
                let y = c[0] * x + filterState![a][s][0]
                filterState![a][s][0] = c[1] * x - c[4] * y + filterState![a][s][1]
                filterState![a][s][1] = c[2] * x - c[5] * y
                x = y
            }
            f[a] = x
        }
        if !(near > Self.gapSeconds) {
            sumMagnitude += (f[0] * f[0] + f[1] * f[1] + f[2] * f[2]).squareRoot()
            nonGapCount += 1
        }
        countInEpoch += 1
        nextGridIndex += 1
        if countInEpoch == Self.gridPointsPerEpoch {
            out.append(EpochActivity(
                activity: sumMagnitude / Self.sampleRate,
                valid: Double(nonGapCount) / Double(Self.gridPointsPerEpoch) > 0.5
            ))
            sumMagnitude = 0
            nonGapCount = 0
            countInEpoch = 0
        }
    }
}
