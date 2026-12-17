"""워치와 같은 방식의 움직임 계산 (배치 버전, 학습·평가용).

워치(Swift)와 똑같이:
- 시작 버튼을 누른 시각(t=0)부터의 가속도만 사용 (그 전 데이터 없음)
- 32 Hz 격자로 선형 보간, 가까운 샘플이 5초 넘게 떨어진 격자점은 '빈 곳'
- 0.25~3 Hz 4차 버터워스 대역통과를 한 방향(인과)으로 적용, 초기 상태는 첫 샘플 기준 정상상태
- 크기 합 / 32 = 30초 epoch 활동량, 빈 곳이 절반 넘으면 그 epoch 은 '무효'
"""
import numpy as np
from scipy.signal import butter, sosfilt, sosfilt_zi

FS = 32.0
EPOCH = 30.0
PER = int(FS * EPOCH)  # 960
GAP_S = 5.0
SOS = butter(4, [0.25, 3.0], btype="band", fs=FS, output="sos")
ZI = sosfilt_zi(SOS)  # 단위 입력 기준 정상상태 (섹션 x 2)


def epoch_activity(t, xyz, t_start=0.0):
    """t: 샘플 시각(초, 오름차순, 중복 없음), xyz: (n,3) g 단위.
    반환: act (완성된 epoch 수,), valid (bool)
    격자점은 t_start + k/FS 이고, 마지막 샘플 시각 이하인 점만 만든다 (스트리밍과 동일)."""
    m = t >= t_start
    t, xyz = t[m], xyz[m]
    if len(t) == 0:
        return np.zeros(0), np.zeros(0, bool)
    ng = int(np.floor((t[-1] - t_start) * FS + 1e-9)) + 1
    tg = t_start + np.arange(ng) / FS
    v = np.stack([np.interp(tg, t, xyz[:, k]) for k in range(3)], 1)
    pos = np.clip(np.searchsorted(t, tg), 1, max(1, len(t) - 1))
    if len(t) == 1:
        near = np.abs(t[0] - tg)
    else:
        near = np.minimum(np.abs(t[pos] - tg), np.abs(t[pos - 1] - tg))
    gap = near > GAP_S
    f = np.empty_like(v)
    for k in range(3):
        f[:, k], _ = sosfilt(SOS, v[:, k], zi=ZI * v[0, k])
    mag = np.sqrt((f ** 2).sum(1))
    mag[gap] = 0.0
    n = ng // PER
    act = mag[: n * PER].reshape(n, PER).sum(1) / FS
    valid = (~gap[: n * PER]).reshape(n, PER).mean(1) > 0.5
    return act, valid


def trail(x, n, fn):
    out = np.empty(len(x))
    for i in range(len(x)):
        out[i] = fn(x[max(0, i - n + 1): i + 1])
    return out


def features(act, valid):
    la = np.where(valid, np.log1p(act), 0.0)
    a5 = trail(la, 10, np.mean)
    a15 = trail(la, 30, np.mean)
    amax10 = trail(la, 20, np.max)
    still10 = trail((la < 0.5).astype(float), 20, np.mean)
    return np.stack([a5, a15, amax10, still10], 1)


NAMES = ["move_5m", "move_15m", "move_max_10m", "still_frac_10m"]


def prob(X, model):
    z = (X - np.array(model["mean"])) / np.array(model["scale"])
    s = model["intercept"] + z @ np.array(model["coef"])
    return 1.0 / (1.0 + np.exp(-s))


def detect(p, valid, thr, k, warmup=0):
    """p>=thr 이고 유효한 epoch 이 k개 연속이면 (첫 epoch, 확정 epoch).
    무효 epoch 은 연속을 끊는다. 시작 후 warmup epoch 동안은 연속을 세지 않는다
    (막 누웠을 때 움직임 창이 덜 차서 바로 '잠'으로 보는 것을 막음)."""
    run = 0
    for i in range(len(p)):
        run = run + 1 if (i >= warmup and p[i] >= thr and valid[i]) else 0
        if run >= k:
            return i - k + 1, i
    return None, None
