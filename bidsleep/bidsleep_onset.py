#!/usr/bin/env python3
"""BIDSleep(애플워치 가속도 + Dreem 2 헤드밴드 라벨)로 '가속도만으로 잠든 시점' 모델을 학습·검증한다.

한 파일로 끝나게 만들었다 (워치와 같은 움직임 계산 포함).
필요: python3, numpy, scipy, scikit-learn  (pip3 install numpy scipy scikit-learn pandas)

사용:
  python3 bidsleep_onset.py <BIDSleep 폴더> [--out 결과폴더] [--jobs 4]
  <BIDSleep 폴더> 안에 Bidslab00/, Bidslab02/ ... 가 있어야 한다 (zip 을 푼 위치).

결과(결과폴더, 기본 ./bidsleep_out):
  summary.txt   사람이 읽는 요약 (이 파일 내용을 보내 주면 됨)
  results.json  밤별 결과와 모든 수치
  model_bid.json  워치에 넣을 모델 (가속도만)
  cache/        밤별 epoch 계산 결과 (다시 돌릴 때 빠름)
"""
import argparse, json, os, sys, time, glob
from concurrent.futures import ProcessPoolExecutor
from datetime import datetime, timezone
import numpy as np
from scipy.signal import butter, sosfilt, sosfilt_zi

# ---------------- 워치와 같은 움직임 계산 (watch-app/tools/pipeline.py 와 동일) ----------------
FS, EPOCH = 32.0, 30.0
PER = int(FS * EPOCH)
GAP_S = 5.0
SOS = butter(4, [0.25, 3.0], btype="band", fs=FS, output="sos")
ZI = sosfilt_zi(SOS)
# 미세 움직임(호흡 대역) 시험용: 0.1~0.6 Hz
SOS_R = butter(2, [0.1, 0.6], btype="band", fs=FS, output="sos")
ZI_R = sosfilt_zi(SOS_R)


def grid(t, xyz):
    ng = int(np.floor(t[-1] * FS + 1e-9)) + 1
    tg = np.arange(ng) / FS
    v = np.stack([np.interp(tg, t, xyz[:, k]) for k in range(3)], 1)
    pos = np.clip(np.searchsorted(t, tg), 1, max(1, len(t) - 1))
    near = np.minimum(np.abs(t[pos] - tg), np.abs(t[pos - 1] - tg)) if len(t) > 1 else np.abs(t[0] - tg)
    return v, near > GAP_S


def epochs(t, xyz):
    """t: 시작 버튼 기준 초(0 이상), xyz: g. 반환 act, valid, micro(n,2)"""
    m = t >= 0
    t, xyz = t[m], xyz[m]
    if len(t) < 2:
        return np.zeros(0), np.zeros(0, bool), np.zeros((0, 2))
    v, gap = grid(t, xyz)
    f = np.empty_like(v)
    r = np.empty_like(v)
    for k in range(3):
        f[:, k], _ = sosfilt(SOS, v[:, k], zi=ZI * v[0, k])
        r[:, k], _ = sosfilt(SOS_R, v[:, k], zi=ZI_R * v[0, k])
    mag = np.sqrt((f ** 2).sum(1))
    mag[gap] = 0.0
    n = len(v) // PER
    act = mag[: n * PER].reshape(n, PER).sum(1) / FS
    valid = (~gap[: n * PER]).reshape(n, PER).mean(1) > 0.5
    # 미세 움직임: 호흡 대역 세기(로그 RMS)와 규칙성(2~8초 주기 자기상관 최대값)
    micro = np.zeros((n, 2))
    lags = np.arange(int(2 * FS), int(8 * FS) + 1, 4)
    for i in range(n):
        seg = r[i * PER:(i + 1) * PER]
        ax = seg[:, np.argmax(seg.var(0))]
        ax = ax - ax.mean()
        rms = np.sqrt((seg ** 2).sum(1).mean())
        micro[i, 0] = np.log10(rms + 1e-6)
        den = (ax * ax).sum()
        if den <= 0:
            continue
        micro[i, 1] = max((ax[:-L] * ax[L:]).sum() / den for L in lags)
    return act, valid, micro


def trail(x, n, fn):
    return np.array([fn(x[max(0, i - n + 1): i + 1]) for i in range(len(x))])


def feats(act, valid, micro=None):
    la = np.where(valid, np.log1p(act), 0.0)
    cols = [trail(la, 10, np.mean), trail(la, 30, np.mean), trail(la, 20, np.max),
            trail((la < 0.5).astype(float), 20, np.mean)]
    if micro is not None:
        cols += [trail(np.where(valid, micro[:, 0], -6.0), 10, np.mean),
                 trail(np.where(valid, micro[:, 1], 0.0), 10, np.mean)]
    return np.stack(cols, 1)


def detect(p, valid, thr, k, warm):
    run = 0
    for i in range(len(p)):
        run = run + 1 if (i >= warm and p[i] >= thr and valid[i]) else 0
        if run >= k:
            return i - k + 1, i
    return None, None


# 지금 워치 초안에 들어 있는 모델 (Walch 2019, 실험실 31명으로 학습)
WALCH = {"mean": [0.10504199094849051, 0.11046312940714413, 0.6432866911142627, 0.9462868125679865],
         "scale": [0.1523686171026303, 0.1309986975997828, 0.6536063565755972, 0.09754650220310185],
         "coef": [-0.580216149994919, -0.5332702811385182, -0.4362756844349723, 0.09961250175965435],
         "intercept": 0.6094716981533368, "thr": 0.5, "k": 6, "warm": 10}

# ---------------- 데이터 읽기 ----------------

def read_motion(path):
    with open(path) as fh:
        first = fh.readline()
    has_header = any(c.isalpha() for c in first.replace("e-", "").replace("E-", "").replace("e+", ""))
    try:
        import pandas as pd
        df = pd.read_csv(path, header=0 if has_header else None)
        cols = [str(c).lower() for c in df.columns]
        a = df.to_numpy(dtype=float)
    except ImportError:
        a = np.loadtxt(path, delimiter=",", skiprows=1 if has_header else 0)
        cols = [c.strip().lower() for c in first.split(",")] if has_header else []
    ti, xi = 0, [1, 2, 3]
    if cols and has_header:
        for i, c in enumerate(cols):
            if "time" in c or c in ("t", "ts", "timestamp"):
                ti = i
        named = [next((i for i, c in enumerate(cols) if c.strip().endswith(ax) or c.strip() == ax), None) for ax in "xyz"]
        if all(n is not None for n in named) and len(set(named)) == 3:
            xi = named
    t, xyz = a[:, ti], a[:, xi]
    ok = np.isfinite(t) & np.isfinite(xyz).all(1)
    t, xyz = t[ok], xyz[ok]
    o = np.argsort(t, kind="stable")
    t, xyz = t[o], xyz[o]
    t, idx = np.unique(t, return_index=True)
    xyz = xyz[idx]
    if t.size and t[0] > 1e11:  # 밀리초
        t = t / 1000.0
    scale = 1.0
    if len(xyz) and np.median(np.linalg.norm(xyz, axis=1)) > 4:  # m/s^2 → g
        scale = 9.80665
        xyz = xyz / scale
    return t, xyz, scale


def parse_start(v):
    """recStart → 후보 Unix 시각 목록 [(이름, 값)]. 미국 동부시간 문자열이 기본."""
    from zoneinfo import ZoneInfo
    while isinstance(v, np.ndarray):
        v = v.item() if v.size == 1 else ("".join(map(str, v.ravel())) if v.dtype.kind in "US" else v.ravel()[0])
    if isinstance(v, bytes):
        v = v.decode()
    out = []
    if isinstance(v, (int, float, np.number)):
        x = float(v)
        if x > 1e11:
            out.append(("unix_ms", x / 1000))
        elif x > 1e8:
            out.append(("unix", x))
        elif 7e5 < x < 8e5:  # MATLAB datenum (동부시간 벽시계로 가정)
            from datetime import timedelta
            dt = datetime.fromordinal(int(x) - 366) + timedelta(days=x % 1)
            out.append(("datenum_ET", dt.replace(tzinfo=ZoneInfo("America/New_York")).timestamp()))
            out.append(("datenum_UTC", dt.replace(tzinfo=timezone.utc).timestamp()))
        return out
    s = str(v).strip()
    fmts = ["%Y-%m-%d %H:%M:%S.%f", "%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S.%f", "%Y-%m-%dT%H:%M:%S",
            "%m/%d/%Y %H:%M:%S", "%m/%d/%Y %I:%M:%S %p", "%d-%b-%Y %H:%M:%S", "%Y/%m/%d %H:%M:%S",
            "%Y-%m-%d %H:%M", "%m/%d/%Y %H:%M"]
    s2 = s.replace(" EST", "").replace(" EDT", "").replace(" ET", "")
    try:
        dt = datetime.fromisoformat(s2)
        if dt.tzinfo is not None:
            return [("iso_tz", dt.timestamp())]
    except ValueError:
        dt = None
        for f in fmts:
            try:
                dt = datetime.strptime(s2, f)
                break
            except ValueError:
                pass
    if dt is None:
        raise ValueError(f"recStart 형식을 못 읽음: {s!r}")
    return [("ET", dt.replace(tzinfo=ZoneInfo("America/New_York")).timestamp()),
            ("UTC", dt.replace(tzinfo=timezone.utc).timestamp())]


def read_labels(path):
    from scipy.io import loadmat
    m = loadmat(path, squeeze_me=True)
    lab, src = None, None
    for key in ("expert_label", "dreem_label"):
        if key in m:
            a = np.asarray(m[key]).astype(float).ravel()
            if a.size and np.isfinite(a).any() and not np.all(np.isin(a, [5])):
                lab, src = a, key
                break
    if lab is None:
        raise ValueError("라벨 없음")
    lab = np.where(np.isfinite(lab), lab, 5).astype(int)
    return lab, src, parse_start(m["recStart"]), str(m["recStart"])


def find_file(d, stem, exts):
    for e in exts:
        hits = glob.glob(os.path.join(d, f"{stem}*{e}"))
        if hits:
            return sorted(hits)[0]
    return None


def night_dirs(root):
    out = []
    for subj in sorted(glob.glob(os.path.join(root, "**", "Bidslab*"), recursive=True)):
        if not os.path.isdir(subj) or os.path.basename(os.path.dirname(subj)).startswith("Bidslab"):
            continue
        for dirpath, _, files in os.walk(subj):
            if any(f.startswith("motion") for f in files) and any(f.startswith("labels") for f in files):
                out.append((os.path.basename(subj), dirpath))
    return out


def process_night(arg):
    subj, d, cache = arg
    key = subj + "_" + "_".join(os.path.normpath(d).split(os.sep)[-2:])
    cp = os.path.join(cache, key + ".npz")
    if os.path.exists(cp):
        z = np.load(cp, allow_pickle=False)
        return {k: z[k] for k in z.files} | {"key": key, "subject": subj}
    try:
        lab, src, starts, raw_start = read_labels(find_file(d, "labels", [".mat"]))
        t, xyz, scale = read_motion(find_file(d, "motion", [".csv"]))
        span = len(lab) * EPOCH
        best = None
        for name, t0 in starts:  # 라벨 구간과 가장 많이 겹치는 해석을 고른다
            ov = np.clip(min(t[-1], t0 + span) - max(t[0], t0), 0, None) / span
            if best is None or ov > best[2]:
                best = (name, t0, ov)
        name, t0, ov = best
        act, valid, micro = epochs(t - t0, xyz)
        n = min(len(act), len(lab))
        fs = float(1 / np.median(np.diff(t))) if len(t) > 1 else 0.0
        res = {"act": act[:n], "valid": valid[:n], "micro": micro[:n], "label": lab[:n],
               "t0": np.float64(t0), "overlap": np.float64(ov), "fs": np.float64(fs),
               "scale": np.float64(scale), "start_mode": np.array(name), "label_src": np.array(src),
               "raw_start": np.array(raw_start), "pre_s": np.float64(t0 - t[0])}
        np.savez(cp, **res)
        return res | {"key": key, "subject": subj}
    except Exception as e:  # 한 밤이 깨져도 계속
        return {"key": key, "subject": subj, "error": repr(e)}


# ---------------- 평가 ----------------
SLEEP = (1, 2, 3, 4)


def true_onset(lab):
    i = np.where(np.isin(lab, SLEEP))[0]
    return int(i[0]) if len(i) else None


def fit(X, y):
    from sklearn.linear_model import LogisticRegression
    from sklearn.preprocessing import StandardScaler
    sc = StandardScaler().fit(X)
    m = LogisticRegression(max_iter=3000, class_weight="balanced").fit(sc.transform(X), y)
    return {"mean": sc.mean_.tolist(), "scale": sc.scale_.tolist(), "coef": m.coef_[0].tolist(),
            "intercept": float(m.intercept_[0])}


def prob(m, X):
    k = len(m["coef"])
    z = (X[:, :k] - np.array(m["mean"])) / np.array(m["scale"])
    return 1 / (1 + np.exp(-(m["intercept"] + z @ np.array(m["coef"]))))


THR = [0.5, 0.6, 0.7, 0.8, 0.9]
KS = [4, 6, 8, 10, 14, 20]
WS = [0, 10, 20]


def onset_err(p, v, o, thr, k, w):
    d, _ = detect(p, v, thr, k, w)
    return 60.0 if d is None else min(abs(d - o) * EPOCH / 60, 60.0)


def tune(ps, vs, os_):
    best = None
    for thr in THR:
        for k in KS:
            for w in WS:
                e = np.mean([onset_err(p, v, o, thr, k, w) for p, v, o in zip(ps, vs, os_)])
                if best is None or e < best[0]:
                    best = (e, thr, k, w)
    return best[1:]


def stats(errs_signed, missed):
    a = np.abs(np.array(errs_signed, float))
    if not len(a):
        return {}
    return {"nights": int(len(a) + missed), "missed": int(missed), "mean_abs_min": round(float(a.mean()), 1),
            "median_abs_min": round(float(np.median(a)), 1), "within10_pct": round(100 * float((a <= 10).mean())),
            "within20_pct": round(100 * float((a <= 20).mean())), "p90_abs_min": round(float(np.percentile(a, 90)), 1),
            "mean_signed_min": round(float(np.mean(errs_signed)), 1)}


def auc(y, p):
    from sklearn.metrics import roc_auc_score
    return round(float(roc_auc_score(y, p)), 3) if len(set(y)) == 2 else None


def run_variant(nights, use_micro, folds):
    subj = sorted({n["subject"] for n in nights})
    rng = np.random.RandomState(0)
    order = rng.permutation(subj)
    fold_of = {s: i % folds for i, s in enumerate(order)}
    X = [feats(n["act"], n["valid"], n["micro"] if use_micro else None) for n in nights]
    det = [None] * len(nights)
    P = [None] * len(nights)
    params = []
    for f in range(folds):
        tr = [i for i, n in enumerate(nights) if fold_of[n["subject"]] != f]
        te = [i for i, n in enumerate(nights) if fold_of[n["subject"]] == f]
        rows_X, rows_y = [], []
        for i in tr:
            m = np.isin(nights[i]["label"], [0, 1, 2, 3, 4]) & nights[i]["valid"]
            rows_X.append(X[i][m]); rows_y.append(np.isin(nights[i]["label"][m], SLEEP).astype(int))
        model = fit(np.vstack(rows_X), np.concatenate(rows_y))
        thr, k, w = tune([prob(model, X[i]) for i in tr], [nights[i]["valid"] for i in tr],
                         [nights[i]["onset"] for i in tr])
        params.append([thr, k, w])
        for i in te:
            P[i] = prob(model, X[i])
            det[i] = detect(P[i], nights[i]["valid"], thr, k, w)
    return det, P, params


def evaluate(nights, det, P, name):
    errs, missed, ys, ps, delays = [], 0, [], [], []
    for n, (d, c), p in zip(nights, det, P):
        m = np.isin(n["label"], [0, 1, 2, 3, 4]) & n["valid"]
        ys.append(np.isin(n["label"][m], SLEEP).astype(int)); ps.append(p[m])
        if d is None:
            missed += 1
        else:
            errs.append((d - n["onset"]) * EPOCH / 60)
            delays.append((c + 1 - d) * EPOCH / 60)
    s = stats(errs, missed)
    s["epoch_auc"] = auc(np.concatenate(ys), np.concatenate(ps))
    s["name"] = name
    return s


def personal_window(nights, det, default_lat=22.0, hist_n=14):
    """알람 창 평가. 창 = 시작 + N + max(0, 예상 잠드는 시간 - 15분), 30분.
    울림 = 감지한 잠든 시각 + N 을 창 안으로 자른 값. 오차 = 울림 - (정답 잠든 시각 + N). N 은 상쇄된다."""
    by = {}
    for i, n in enumerate(nights):
        by.setdefault(n["subject"], []).append(i)
    strategies = {"default22": [], "personal_detected": [], "personal_true": []}
    cover = {k: [] for k in strategies}
    for s, idx in by.items():
        idx.sort(key=lambda i: float(nights[i]["t0"]))
        hist_det, hist_true = [], []
        for j, i in enumerate(idx):
            n = nights[i]
            true = n["onset"] * EPOCH / 60
            d = det[i][0]
            dmin = None if d is None else d * EPOCH / 60
            lats = {"default22": default_lat,
                    "personal_detected": float(np.median(hist_det[-hist_n:])) if hist_det else default_lat,
                    "personal_true": float(np.median(hist_true[-hist_n:])) if hist_true else default_lat}
            for k, lat in lats.items():
                ws = max(0.0, lat - 15)
                we = ws + 30
                target = dmin if dmin is not None else 0.0
                ring = min(max(target, ws), we - 1)
                if j > 0 or k == "default22":
                    strategies[k].append(ring - true)
                    cover[k].append(ws <= true <= we - 1)
            if dmin is not None:
                hist_det.append(dmin)
            hist_true.append(true)
    out = {}
    for k in strategies:
        a = np.abs(strategies[k])
        out[k] = {"nights": len(a), "in_window_pct": round(100 * float(np.mean(cover[k]))),
                  "alarm_mean_abs_min": round(float(a.mean()), 1), "alarm_within10_pct": round(100 * float((a <= 10).mean())),
                  "alarm_within20_pct": round(100 * float((a <= 20).mean())), "alarm_p90_min": round(float(np.percentile(a, 90)), 1)}
    out["note"] = "personal_* 은 각 사람의 둘째 밤부터 (첫 밤은 기록이 없어 default22 와 같음)"
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("root")
    ap.add_argument("--out", default="bidsleep_out")
    ap.add_argument("--jobs", type=int, default=max(1, (os.cpu_count() or 2) - 1))
    ap.add_argument("--folds", type=int, default=5)
    a = ap.parse_args()
    cache = os.path.join(a.out, "cache")
    os.makedirs(cache, exist_ok=True)
    nd = night_dirs(a.root)
    if not nd:
        sys.exit(f"{a.root} 안에서 Bidslab*/.../motion.csv + labels.mat 를 못 찾았어요")
    print(f"밤 {len(nd)}개 발견, 계산 시작 (처음엔 밤당 수십 초, 두 번째부터는 캐시)", flush=True)
    t_start = time.time()
    raw = []
    with ProcessPoolExecutor(a.jobs) as ex:
        for i, r in enumerate(ex.map(process_night, [(s, d, cache) for s, d in nd])):
            raw.append(r)
            if (i + 1) % 10 == 0 or i + 1 == len(nd):
                print(f"  {i + 1}/{len(nd)}  ({time.time() - t_start:.0f}초)", flush=True)
    nights, dropped = [], []
    for r in raw:
        if "error" in r:
            dropped.append((r["key"], r["error"])); continue
        o = true_onset(r["label"])
        bad = None
        if o is None: bad = "잠 라벨 없음"
        elif float(r["overlap"]) < 0.5: bad = f"워치와 라벨 시간이 안 겹침({float(r['overlap']):.2f})"
        elif r["valid"][: max(o + 60, 120)].mean() < 0.8: bad = "잠들기 전후 워치 데이터 빈 곳 많음"
        elif o < 1: bad = "시작부터 잠 라벨"
        if bad:
            dropped.append((r["key"], bad)); continue
        r["onset"] = o
        nights.append(r)
    print(f"쓸 수 있는 밤 {len(nights)}개 / 사람 {len({n['subject'] for n in nights})}명, 뺀 밤 {len(dropped)}개", flush=True)

    res = {"n_nights": len(nights), "n_subjects": len({n["subject"] for n in nights}), "dropped": dropped}
    res["data_check"] = {
        "watch_rate_hz_median": round(float(np.median([n["fs"] for n in nights])), 1),
        "units_scaled_from_ms2": int(sum(float(n["scale"]) != 1.0 for n in nights)),
        "start_mode_counts": {m: int(sum(str(n["start_mode"]) == m for n in nights)) for m in sorted({str(n["start_mode"]) for n in nights})},
        "label_src_counts": {m: int(sum(str(n["label_src"]) == m for n in nights)) for m in sorted({str(n["label_src"]) for n in nights})},
        "overlap_min": round(float(min(n["overlap"] for n in nights)), 2),
        "watch_started_before_label_min_median": round(float(np.median([n["pre_s"] for n in nights])) / 60, 1),
        "recStart_examples": [str(n["raw_start"]) for n in nights[:3]],
    }
    lat = np.array([n["onset"] * EPOCH / 60 for n in nights])
    res["true_latency_min"] = {"median": round(float(np.median(lat)), 1), "p90": round(float(np.percentile(lat, 90)), 1),
                               "max": round(float(lat.max()), 1)}
    # 개인 안에서 잠드는 시간이 얼마나 흔들리는지 (개인 학습이 의미 있는지)
    by = {}
    for n in nights:
        by.setdefault(n["subject"], []).append(n["onset"] * EPOCH / 60)
    within = [np.std(v) for v in by.values() if len(v) >= 3]
    res["latency_spread"] = {"within_person_sd_median_min": round(float(np.median(within)), 1),
                             "between_person_sd_of_medians_min": round(float(np.std([np.median(v) for v in by.values()])), 1)}

    # A. 지금 워치 모델 그대로 (Walch 학습)
    PA = [prob(WALCH, feats(n["act"], n["valid"])) for n in nights]
    DA = [detect(p, n["valid"], WALCH["thr"], WALCH["k"], WALCH["warm"]) for p, n in zip(PA, nights)]
    variants = {"A_current_walch_model": (DA, PA, [[0.5, 6, 10]])}
    print("B: BIDSleep 로 다시 학습 (가속도 4특징)", flush=True)
    variants["B_bid_motion4"] = run_variant(nights, False, a.folds)
    print("C: + 미세 움직임(호흡 대역) 2특징", flush=True)
    variants["C_bid_motion4_micro2"] = run_variant(nights, True, a.folds)
    res["onset"] = {}
    for k, (D, P, params) in variants.items():
        s = evaluate(nights, D, P, k)
        s["params_per_fold"] = params
        s["alarm_window"] = personal_window(nights, D)
        res["onset"][k] = s
    # 최종 모델: B/C 중 평균 오차가 작은 것으로 전체 데이터 학습
    # 미세 움직임 특징은 워치 코드가 더 복잡해지므로 평균 0.5분 넘게 좋아질 때만 쓴다
    eb, ec = res["onset"]["B_bid_motion4"]["mean_abs_min"], res["onset"]["C_bid_motion4_micro2"]["mean_abs_min"]
    best = "C_bid_motion4_micro2" if ec < eb - 0.5 else "B_bid_motion4"
    use_micro = best.startswith("C")
    Xs, ys = [], []
    for n in nights:
        m = np.isin(n["label"], [0, 1, 2, 3, 4]) & n["valid"]
        Xs.append(feats(n["act"], n["valid"], n["micro"] if use_micro else None)[m]); ys.append(np.isin(n["label"][m], SLEEP).astype(int))
    model = fit(np.vstack(Xs), np.concatenate(ys))
    ps = [prob(model, feats(n["act"], n["valid"], n["micro"] if use_micro else None)) for n in nights]
    thr, k, w = tune(ps, [n["valid"] for n in nights], [n["onset"] for n in nights])
    model.update({"thr": thr, "k": k, "warm": w, "features": ["move_5m", "move_15m", "move_max_10m", "still_frac_10m"] + (["resp_rms_5m", "resp_reg_5m"] if use_micro else []),
                  "trained_on": f"BIDSleep {len(nights)} nights", "variant": best})
    res["final_model"] = model
    res["per_night"] = [{"key": n["key"], "subject": n["subject"], "true_min": n["onset"] / 2,
                         **{k: (None if v[0][i][0] is None else v[0][i][0] / 2) for k, v in variants.items()}}
                        for i, n in enumerate(nights)]
    json.dump(res, open(os.path.join(a.out, "results.json"), "w"), ensure_ascii=False, indent=1)
    json.dump(model, open(os.path.join(a.out, "model_bid.json"), "w"), indent=1)
    lines = [f"BIDSleep: 밤 {res['n_nights']}개, 사람 {res['n_subjects']}명 (뺀 밤 {len(dropped)}개)",
             f"데이터 점검: {json.dumps(res['data_check'], ensure_ascii=False)}",
             f"실제 잠드는 시간(분): {res['true_latency_min']}, 흔들림: {res['latency_spread']}", ""]
    for k, s in res["onset"].items():
        lines.append(f"[{k}] 평균 {s['mean_abs_min']}분, 중앙 {s['median_abs_min']}, 10분내 {s['within10_pct']}%, 20분내 {s['within20_pct']}%, "
                     f"놓침 {s['missed']}, AUC {s['epoch_auc']}, 부호평균 {s['mean_signed_min']}")
        for st, v in s["alarm_window"].items():
            if st != "note":
                lines.append(f"    창 {st}: 창 안 {v['in_window_pct']}%, 알람 오차 평균 {v['alarm_mean_abs_min']}분, 10분내 {v['alarm_within10_pct']}%, 20분내 {v['alarm_within20_pct']}%")
    lines += ["", f"최종 모델: {best}, 설정 {model['thr']}/{model['k']}/{model['warm']}", json.dumps(model)]
    open(os.path.join(a.out, "summary.txt"), "w").write("\n".join(lines) + "\n")
    print("\n".join(lines))
    print(f"\n결과: {os.path.abspath(a.out)}/summary.txt (이 파일을 보내 주세요)")


if __name__ == "__main__":
    main()
