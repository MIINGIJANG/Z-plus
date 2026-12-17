// 자동 생성 파일: tools/gen_swift.py 로 다시 만든다. 손으로 고치지 말 것.
// 학습: Sleep-Accel (Walch 외 2019, PhysioNet, ODC-By 1.0) 31명, 움직임 전용 로지스틱 회귀.

public enum ModelParameters {
    /// 0.25~3 Hz 4차 버터워스 대역통과, 32 Hz. 행마다 [b0, b1, b2, a0, a1, a2]
    public static let sos: [[Double]] = [
        [0.0028667707471255123, 0.005733541494251025, 0.0028667707471255123, 1.0, -1.2157341638575825, 0.39391818283499724],
        [1.0, 2.0, 1.0, 1.0, -1.4176244003537637, 0.6937425092279048],
        [1.0, -2.0, 1.0, 1.0, -1.9005515492976777, 0.9036411984250091],
        [1.0, -2.0, 1.0, 1.0, -1.9650611778367206, 0.9675185255628656]
    ]
    /// 단위 입력에 대한 필터 정상상태 (첫 샘플 값을 곱해서 시작)
    public static let sosInitialState: [[Double]] = [
        [0.061488512371477455, -0.02248394543478634],
        [0.8679310255340045, -0.582411359964878],
        [-0.9322863086526075, 0.9322863086526075],
        [-0.0, 0.0]
    ]
    /// 특징 순서: 최근 5분 평균 움직임, 최근 15분 평균 움직임, 최근 10분 최대 움직임, 최근 10분 정지 비율
    public static let featureMean: [Double] = [0.10504199094849051, 0.11046312940714413, 0.6432866911142627, 0.9462868125679865]
    public static let featureScale: [Double] = [0.1523686171026303, 0.1309986975997828, 0.6536063565755972, 0.09754650220310185]
    public static let coefficients: [Double] = [-0.580216149994919, -0.5332702811385182, -0.4362756844349723, 0.09961250175965435]
    public static let intercept: Double = 0.6094716981533368
    /// log1p(활동량) 이 이 값보다 작으면 '정지'
    public static let stillThreshold: Double = 0.5
    public static let probabilityThreshold: Double = 0.5
    public static let consecutiveEpochs: Int = 6
    public static let warmupEpochs: Int = 10
    public static let epochSeconds: Double = 30.0
}
