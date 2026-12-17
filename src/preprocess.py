"""Sleep-Accel (Walch et al. 2019, PhysioNet) -> 30초 epoch 단위 원시 신호 요약.

출력: <out>/<subject>.npz
  t        : epoch 시작 시각 (PSG 시작 기준 초, 음수 = 잠자리 들기 전)
  act      : epoch 활동량 (0.25~3 Hz 대역통과 가속도 크기의 합, 근사 activity count)
  hr       : epoch 평균 심박 (bpm, 1 Hz 보간 후 평균, 없으면 nan)
  label    : PSG 수면단계 (0 깸, 1~4 NREM, 5 REM, -1 미채점, -9 PSG 구간 밖)

사용: python3 -I preprocess.py <data_dir> <out_dir>
"""
import os
import sys

import numpy as np
from scipy.signal import butter, sosfiltfilt

EPOCH = 30.0
PRE_BED = 2 * 3600  # PSG 시작 전 2시간까지 포함 (실시간 기준선 계산용)
FS = 32.0  # 재표본화 주파수


def load(path, sep=None):
    a = np.loadtxt(path, delimiter=sep)
    return a[np.argsort(a[:, 0])]


def activity(motion, t0, t1):
    m = motion[(motion[:, 0] >= t0) & (motion[:, 0] < t1)]
    _, idx = np.unique(m[:, 0], return_index=True)
    m = m[idx]
    tg = np.arange(t0, t1, 1 / FS)
    # 데이터가 끊긴 구간(5초 이상)은 0으로 둔다
    xyz = np.stack([np.interp(tg, m[:, 0], m[:, k]) for k in (1, 2, 3)], 1)
    gap = np.ones_like(tg, dtype=bool)
    pos = np.searchsorted(m[:, 0], tg)
    pos = np.clip(pos, 1, len(m) - 1)
    near = np.minimum(np.abs(m[pos, 0] - tg), np.abs(m[pos - 1, 0] - tg))
    gap = near > 5
    sos = butter(4, [0.25, 3.0], btype="band", fs=FS, output="sos")
    f = sosfiltfilt(sos, xyz, axis=0)
    mag = np.sqrt((f ** 2).sum(1))
    mag[gap] = 0
    n = int((t1 - t0) // EPOCH)
    per = int(EPOCH * FS)
    act = mag[: n * per].reshape(n, per).sum(1) / FS
    valid = (~gap[: n * per]).reshape(n, per).mean(1) > 0.5
    return act, valid


def main(data_dir, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    ids = sorted(f.split("_")[0] for f in os.listdir(os.path.join(data_dir, "labels")))
    for sid in ids:
        lab = load(os.path.join(data_dir, "labels", f"{sid}_labeled_sleep.txt"))
        hr = load(os.path.join(data_dir, "heart_rate", f"{sid}_heartrate.txt"), sep=",")
        mot = load(os.path.join(data_dir, "motion", f"{sid}_acceleration.txt"))
        psg_start, psg_end = lab[0, 0], lab[-1, 0] + EPOCH
        t0 = max(psg_start - PRE_BED, np.floor((mot[0, 0] - psg_start) / EPOCH + 1) * EPOCH + psg_start)
        t1 = psg_end
        act, valid = activity(mot, t0, t1)
        t = t0 + EPOCH * np.arange(len(act))
        # 심박: 1 Hz 보간, 측정 간격이 2분 넘게 빈 곳은 nan
        h = hr[(hr[:, 0] >= t0 - 600) & (hr[:, 0] < t1 + 600)]
        tg = np.arange(t0, t1, 1.0)
        hv = np.interp(tg, h[:, 0], h[:, 1])
        pos = np.clip(np.searchsorted(h[:, 0], tg), 1, len(h) - 1)
        near = np.minimum(np.abs(h[pos, 0] - tg), np.abs(h[pos - 1, 0] - tg))
        hv[near > 120] = np.nan
        n = len(act)
        hrm = np.nanmean(hv[: n * 30].reshape(n, 30), 1) if np.isfinite(hv).any() else np.full(n, np.nan)
        label = np.full(n, -9)
        li = np.round((lab[:, 0] - t0) / EPOCH).astype(int)
        ok = (li >= 0) & (li < n)
        label[li[ok]] = lab[ok, 1].astype(int)
        act[~valid] = np.nan
        np.savez(os.path.join(out_dir, f"{sid}.npz"), t=t - psg_start, act=act, hr=hrm, label=label)
        print(sid, n, "pre-bed epochs", int((t < psg_start).sum()), "hr nan%", round(float(np.isnan(hrm).mean() * 100), 1))


if __name__ == "__main__":
    import warnings

    warnings.filterwarnings("ignore", category=RuntimeWarning)
    main(sys.argv[1], sys.argv[2])
