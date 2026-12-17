"""모델 계수·필터 계수를 Swift 파일로, 테스트용 기대값을 JSON 으로 만든다.

사용: python3 -I gen_swift.py <model_motion.json> <cache 폴더(epoch npz)> <SleepOnsetCore 폴더>
- Sources/SleepOnsetCore/ModelParameters.swift  (손으로 옮기지 않도록 자동 생성)
- Tests/SleepOnsetCoreTests/Fixtures/synthetic_night.json : 합성 가속도 → epoch·확률·잠든 시점
- Tests/SleepOnsetCoreTests/Fixtures/real_epochs.json     : 실제 피험자 3명 epoch → 확률·잠든 시점
"""
import json
import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pipeline import SOS, ZI  # noqa: E402
from reference_stream import ActivityCounter, OnsetDetector  # noqa: E402


def r(v):
    return repr(float(v))


def synthetic_samples():
    """Swift 테스트(SyntheticNight.swift)와 똑같은 식으로 만드는 40분짜리 50 Hz 가속도."""
    out = []
    n = 40 * 60 * 50
    for i in range(n):
        t = i * 0.02 + ((i * 7919) % 13) * 0.0003
        if 18 * 60 <= t < 18 * 60 + 20:      # 20초 동안 기록 없음 (빈 곳)
            continue
        m = 12 * 60
        if t < m:                             # 처음 12분: 뒤척임
            amp = 0.35 * (1.0 - t / m) + 0.05
            x = amp * math.sin(2 * math.pi * 1.3 * t) + 0.1 * math.sin(2 * math.pi * 0.7 * t)
            y = -0.6 + amp * math.sin(2 * math.pi * 2.1 * t + 1.0)
            z = -0.8 + 0.5 * amp * math.sin(2 * math.pi * 0.4 * t)
        else:                                 # 그 뒤: 거의 정지 + 25분쯤 짧은 뒤척임
            tw = 0.4 * math.sin(2 * math.pi * 1.5 * t) if 25 * 60 <= t < 25 * 60 + 6 else 0.0
            x = 0.002 * math.sin(2 * math.pi * 7.0 * t) + tw
            y = -0.6 + 0.002 * math.sin(2 * math.pi * 5.0 * t)
            z = -0.8 + 0.001 * math.sin(2 * math.pi * 3.0 * t)
        out.append((t, x, y, z))
        if i == 1000:                         # 같은 시각 샘플 한 번 더 (무시돼야 함)
            out.append((t, x + 1.0, y, z))
    return out


def run(model, samples):
    ac, od = ActivityCounter(0.0), OnsetDetector(model)
    ep = []
    for t, x, y, z in samples:
        for a, v in ac.feed(t, x, y, z):
            ep.append([a, v])
            od.push(a, v)
    return ep, od


def main(model_path, cache_dir, core_dir):
    model = json.load(open(model_path))
    rule = model["onset_rule"]
    sos = ",\n        ".join("[" + ", ".join(r(v) for v in row) + "]" for row in SOS)
    zi = ",\n        ".join("[" + ", ".join(r(v) for v in row) + "]" for row in ZI)
    swift = f"""// 자동 생성 파일: tools/gen_swift.py 로 다시 만든다. 손으로 고치지 말 것.
// 학습: Sleep-Accel (Walch 외 2019, PhysioNet, ODC-By 1.0) 31명, 움직임 전용 로지스틱 회귀.

public enum ModelParameters {{
    /// 0.25~3 Hz 4차 버터워스 대역통과, 32 Hz. 행마다 [b0, b1, b2, a0, a1, a2]
    public static let sos: [[Double]] = [
        {sos}
    ]
    /// 단위 입력에 대한 필터 정상상태 (첫 샘플 값을 곱해서 시작)
    public static let sosInitialState: [[Double]] = [
        {zi}
    ]
    /// 특징 순서: 최근 5분 평균 움직임, 최근 15분 평균 움직임, 최근 10분 최대 움직임, 최근 10분 정지 비율
    public static let featureMean: [Double] = [{", ".join(r(v) for v in model["mean"])}]
    public static let featureScale: [Double] = [{", ".join(r(v) for v in model["scale"])}]
    public static let coefficients: [Double] = [{", ".join(r(v) for v in model["coef"])}]
    public static let intercept: Double = {r(model["intercept"])}
    /// log1p(활동량) 이 이 값보다 작으면 '정지'
    public static let stillThreshold: Double = {r(model["still_threshold"])}
    public static let probabilityThreshold: Double = {r(rule["prob_threshold"])}
    public static let consecutiveEpochs: Int = {int(rule["consecutive_epochs"])}
    public static let warmupEpochs: Int = {int(rule["warmup_epochs"])}
    public static let epochSeconds: Double = {r(rule["epoch_seconds"])}
}}
"""
    open(os.path.join(core_dir, "Sources/SleepOnsetCore/ModelParameters.swift"), "w").write(swift)

    fx = os.path.join(core_dir, "Tests/SleepOnsetCoreTests/Fixtures")
    ep, od = run(model, synthetic_samples())
    json.dump({"epochs": ep, "probs": od.probs, "onset": od.onset, "confirmed": od.confirmed},
              open(os.path.join(fx, "synthetic_night.json"), "w"))
    print("synthetic epochs", len(ep), "onset", od.onset, "confirmed", od.confirmed)

    real = []
    for sid in ["46343", "1066528", "6220552"]:
        d = np.load(os.path.join(cache_dir, f"{sid}.npz"))
        o = OnsetDetector(model)
        for a, v in zip(d["act"].tolist(), d["valid"].tolist()):
            o.push(a, v)
        real.append({"subject": sid, "activity": d["act"].tolist(), "valid": d["valid"].tolist(),
                     "probs": o.probs, "onset": o.onset, "confirmed": o.confirmed})
        print(sid, len(o.probs), o.onset, o.confirmed)
    json.dump(real, open(os.path.join(fx, "real_epochs.json"), "w"))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], sys.argv[3])
