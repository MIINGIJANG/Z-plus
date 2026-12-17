"""잠든 시점 감지 + N시간 알람: 특징 계산, 학습, 피험자 단위 교차검증(LOSO) 평가.

사용: python3 -I model.py <epochs_dir> <out_dir>
출력:
  results.json   : 평가 수치
  model.json     : 전체 데이터로 학습한 로지스틱 회귀 계수 + 감지 규칙 (워치 이식용)
  demo.json      : 미리보기 페이지용 피험자별 밤 데이터 (LOSO 예측 확률 포함)
"""
import json
import os
import sys

import numpy as np
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import roc_auc_score
from sklearn.preprocessing import StandardScaler

EP = 30.0
SLEEP = {1, 2, 3, 4, 5}


# ---------- 특징 (실시간: 지난 데이터만 사용) ----------
def trail(x, n, fn):
    out = np.empty_like(x)
    for i in range(len(x)):
        out[i] = fn(x[max(0, i - n + 1): i + 1])
    return out


def ffill(x, default):
    y = x.copy()
    last = default
    for i in range(len(y)):
        if np.isfinite(y[i]):
            last = y[i]
        else:
            y[i] = last
    return y


def causal_features(d, use_time=False):
    la = np.log1p(np.nan_to_num(d["act"], nan=0.0))
    hr = d["hr"]
    first = hr[np.isfinite(hr)][0] if np.isfinite(hr).any() else 70.0
    hr = ffill(hr, first)
    a5 = trail(la, 10, np.mean)            # 최근 5분 평균 움직임
    a15 = trail(la, 30, np.mean)           # 최근 15분 평균 움직임
    amax10 = trail(la, 20, np.max)         # 최근 10분 최대 움직임
    still10 = trail((la < 0.5).astype(float), 20, np.mean)  # 최근 10분 중 정지 비율
    hr5 = trail(hr, 10, np.mean)
    base = trail(hr, 120, np.median)       # 최근 1시간 심박 중앙값 (개인 기준선)
    spread = trail(hr, 120, np.std) + 2.0
    hr_rel = (hr5 - base) / spread          # 기준선 대비 심박이 얼마나 내려갔는지
    hr_sd10 = trail(hr, 20, np.std)         # 최근 10분 심박 흔들림
    cols = [a5, a15, amax10, still10, hr_rel, hr_sd10]
    names = ["move_5m", "move_15m", "move_max_10m", "still_frac_10m", "hr_vs_baseline", "hr_sd_10m"]
    if use_time:
        cols.append(np.clip(d["t"] / 3600.0, 0, None))
        names.append("hours_since_start")
    return np.stack(cols, 1), names


def centered_features(d):
    """Walch 논문처럼 앞뒤 데이터를 모두 보는 특징 (실시간 불가, 비교용)."""
    la = np.log1p(np.nan_to_num(d["act"], nan=0.0))
    hr = ffill(d["hr"], np.nanmean(d["hr"]))
    n = len(la)
    k = np.exp(-0.5 * (np.arange(-6, 7) * EP / 50.0) ** 2)
    k /= k.sum()
    ag = np.convolve(la, k, mode="same")
    m = d["t"] >= 0
    hrn = (hr - hr[m].mean()) / (np.percentile(np.abs(hr[m] - hr[m].mean()), 90) + 1e-6)
    hsd = np.array([hrn[max(0, i - 10): i + 10].std() for i in range(n)])
    return np.stack([ag, hsd], 1), ["move_gauss", "hr_sd_centered"]


def mlp():
    return LogisticRegression(max_iter=2000, C=1.0, class_weight="balanced")


# ---------- 잠든 시점 ----------
def true_onset(lab, t):
    idx = np.where((t >= 0) & np.isin(lab, list(SLEEP)))[0]
    return idx[0] if len(idx) else None


def persistent_onset(lab, t, run=20):
    s = np.isin(lab, list(SLEEP)) & (t >= 0)
    for i in range(len(s) - run):
        if s[i: i + run].all():
            return i
    return None


def detect(score, t, thr, k):
    """score >= thr 가 k epoch 연속이면 그 연속 구간 첫 epoch 을 잠든 시점으로 (소급)."""
    ok = (score >= thr) & (t >= 0)
    run = 0
    for i in range(len(ok)):
        run = run + 1 if ok[i] else 0
        if run >= k:
            return i - k + 1, i  # (잠든 시점, 감지가 확정된 시점)
    return None, None


THR = [0.5, 0.6, 0.7, 0.8, 0.85, 0.9]
KS = [4, 6, 8, 10, 14, 20]


def tune(scores, ts, labs, thrs=THR, ks=KS):
    best = None
    for thr in thrs:
        for k in ks:
            errs = []
            for s, t, l in zip(scores, ts, labs):
                o = true_onset(l, t)
                d, _ = detect(s, t, thr, k)
                if o is None:
                    continue
                errs.append(60.0 if d is None else min(abs(d - o) * EP / 60, 60.0))
            e = float(np.mean(errs))
            if best is None or e < best[0]:
                best = (e, thr, k)
    return best[1], best[2]


def fit_predict(Xtr, ytr, Xte):
    sc = StandardScaler().fit(Xtr)
    m = mlp().fit(sc.transform(Xtr), ytr)
    return m.predict_proba(sc.transform(Xte))[:, 1], m, sc


def rows(X, d):
    m = np.isin(d["label"], [0, 1, 2, 3, 4, 5])
    return X[m], np.isin(d["label"][m], list(SLEEP)).astype(int)


def wake_at_sens(y, p, sens=0.9):
    thr = np.quantile(p[y == 1], 1 - sens)
    return float(((p < thr) & (y == 0)).sum() / max(1, (y == 0).sum())), float(((p >= thr) == y).mean())


def main(ep_dir, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    subs = sorted(f[:-4] for f in os.listdir(ep_dir) if f.endswith(".npz"))
    D = {s: dict(np.load(os.path.join(ep_dir, s + ".npz"))) for s in subs}
    variants = {
        "realtime": lambda d: causal_features(d, False),
        "realtime_plus_time": lambda d: causal_features(d, True),
        "motion_only_realtime": lambda d: (causal_features(d)[0][:, :4], causal_features(d)[1][:4]),
        "walch_style_centered": centered_features,
    }
    res = {"n_subjects": len(subs), "variants": {}}
    oof_rt = {}
    for vname, fx in variants.items():
        F = {s: fx(D[s])[0] for s in subs}
        allp, ally = [], []
        oof = {}
        for s in subs:
            tr = [u for u in subs if u != s]
            Xtr = np.concatenate([rows(F[u], D[u])[0] for u in tr])
            ytr = np.concatenate([rows(F[u], D[u])[1] for u in tr])
            p, _, _ = fit_predict(Xtr, ytr, F[s])
            oof[s] = p
            xr, yr = rows(p[:, None], D[s])
            allp.append(xr[:, 0])
            ally.append(yr)
        P, Y = np.concatenate(allp), np.concatenate(ally)
        wake, acc = wake_at_sens(Y, P)
        res["variants"][vname] = {"auc": round(float(roc_auc_score(Y, P)), 3),
                                  "wake_correct_at_90pct_sleep_correct": round(wake, 3),
                                  "accuracy_at_90pct_sleep_correct": round(acc, 3)}
        if vname == "realtime":
            oof_rt = oof
        print(vname, res["variants"][vname], flush=True)

    # ---------- 잠든 시점 감지 평가 (중첩 LOSO: 문턱값·연속시간도 훈련 피험자로만 고름) ----------
    def onset_eval(feat_fn, score_is_prob=True, name=""):
        F = {s: feat_fn(D[s]) for s in subs}
        out = []
        for s in subs:
            tr = [u for u in subs if u != s]
            if score_is_prob:
                inner = []
                for v in tr:
                    tr2 = [u for u in tr if u != v]
                    Xtr = np.concatenate([rows(F[u], D[u])[0] for u in tr2])
                    ytr = np.concatenate([rows(F[u], D[u])[1] for u in tr2])
                    inner.append(fit_predict(Xtr, ytr, F[v])[0])
                thr, k = tune(inner, [D[v]["t"] for v in tr], [D[v]["label"] for v in tr])
                Xtr = np.concatenate([rows(F[u], D[u])[0] for u in tr])
                ytr = np.concatenate([rows(F[u], D[u])[1] for u in tr])
                score = fit_predict(Xtr, ytr, F[s])[0]
            else:  # 움직임 정지 규칙: score = -최근 움직임
                thr, k = tune([F[v] for v in tr], [D[v]["t"] for v in tr], [D[v]["label"] for v in tr],
                              thrs=[-0.3, -0.5, -0.8, -1.0, -1.5, -2.0], ks=[6, 10, 14, 20, 30, 40])
                score = F[s]
            t, lab = D[s]["t"], D[s]["label"]
            o, po = true_onset(lab, t), persistent_onset(lab, t)
            det, conf = detect(score, t, thr, k)
            out.append({"subject": s, "thr": thr, "k": k,
                        "true_onset_min": None if o is None else t[o] / 60,
                        "persistent_onset_min": None if po is None else t[po] / 60,
                        "detected_onset_min": None if det is None else t[det] / 60,
                        "confirmed_at_min": None if conf is None else t[conf] / 60 + 0.5,
                        "score": score})
        errs = np.array([r["detected_onset_min"] - r["true_onset_min"] for r in out
                         if r["detected_onset_min"] is not None and r["true_onset_min"] is not None])
        perr = np.array([r["detected_onset_min"] - r["persistent_onset_min"] for r in out
                         if r["detected_onset_min"] is not None and r["persistent_onset_min"] is not None])
        miss = sum(r["detected_onset_min"] is None for r in out)
        delay = np.array([r["confirmed_at_min"] - r["detected_onset_min"] for r in out if r["detected_onset_min"] is not None])
        summ = {
            "n": len(out), "missed": miss,
            "vs_first_sleep_epoch": {
                "mean_abs_err_min": round(float(np.mean(np.abs(errs))), 1),
                "median_abs_err_min": round(float(np.median(np.abs(errs))), 1),
                "mean_signed_err_min": round(float(np.mean(errs)), 1),
                "within_10min_pct": round(float(np.mean(np.abs(errs) <= 10) * 100)),
                "within_20min_pct": round(float(np.mean(np.abs(errs) <= 20) * 100)),
                "worst_abs_err_min": round(float(np.max(np.abs(errs))), 1)},
            "vs_persistent_sleep_10min": {
                "mean_abs_err_min": round(float(np.mean(np.abs(perr))), 1),
                "median_abs_err_min": round(float(np.median(np.abs(perr))), 1),
                "mean_signed_err_min": round(float(np.mean(perr)), 1)},
            "confirm_delay_min_median": round(float(np.median(delay)), 1),
            "chosen_params": sorted({(r["thr"], r["k"]) for r in out}),
        }
        print(name, json.dumps(summ, ensure_ascii=False), flush=True)
        return summ, out

    rt_feat = lambda d: causal_features(d, False)[0]
    s_rt, out_rt = onset_eval(rt_feat, True, "onset realtime")
    s_mo, _ = onset_eval(lambda d: causal_features(d, False)[0][:, :4], True, "onset motion-only")
    s_rule, _ = onset_eval(lambda d: -causal_features(d, False)[0][:, 0], False, "onset stillness rule")
    res["onset"] = {"realtime_model": s_rt, "motion_only_model": s_mo, "stillness_rule": s_rule}

    # ---------- 알람 평가 (실시간 모델 기준) ----------
    alarm = {}
    for N in (5, 6, 7):
        r1, r2 = [], []
        for r in out_rt:
            d = D[r["subject"]]
            t, lab = d["t"], d["label"]
            if r["detected_onset_min"] is None or r["true_onset_min"] is None:
                continue
            end_min = (t[-1] + EP) / 60
            a = r["detected_onset_min"] + N * 60
            if a <= end_min:
                o = r["true_onset_min"]
                sl = np.isin(lab, list(SLEEP)) & (t / 60 >= o) & (t / 60 < a)
                r1.append({"alarm_err_min": a - (o + N * 60), "true_sleep_min": sl.sum() * EP / 60})
            # 모드2: 감지 후 '잔 것으로 판단된' epoch 만 누적
            i0 = int(np.searchsorted(t / 60, r["detected_onset_min"]))
            asleep = r["score"] >= 0.5
            cum = np.cumsum(asleep[i0:]) * EP / 60
            hit = np.where(cum >= N * 60)[0]
            if len(hit):
                a2 = t[i0 + hit[0]] / 60 + 0.5
                o = r["true_onset_min"]
                sl = np.isin(lab, list(SLEEP)) & (t / 60 >= o) & (t / 60 < a2)
                r2.append({"true_sleep_min": sl.sum() * EP / 60})
        alarm[f"{N}h"] = {
            "mode_since_onset": {
                "n": len(r1),
                "mean_abs_alarm_err_min": round(float(np.mean([abs(x["alarm_err_min"]) for x in r1])), 1) if r1 else None,
                "true_sleep_mean_min": round(float(np.mean([x["true_sleep_min"] for x in r1])), 1) if r1 else None,
                "true_sleep_min_range": [round(min(x["true_sleep_min"] for x in r1)), round(max(x["true_sleep_min"] for x in r1))] if r1 else None},
            "mode_sleep_only": {
                "n": len(r2),
                "true_sleep_mean_min": round(float(np.mean([x["true_sleep_min"] for x in r2])), 1) if r2 else None,
                "mean_abs_err_vs_target_min": round(float(np.mean([abs(x["true_sleep_min"] - N * 60) for x in r2])), 1) if r2 else None}}
    res["alarm"] = alarm
    print(json.dumps(alarm, ensure_ascii=False), flush=True)

    # ---------- 워치 이식용 최종 모델 ----------
    F = {s: rt_feat(D[s]) for s in subs}
    X = np.concatenate([rows(F[u], D[u])[0] for u in subs])
    y = np.concatenate([rows(F[u], D[u])[1] for u in subs])
    sc = StandardScaler().fit(X)
    m = mlp().fit(sc.transform(X), y)
    thr, k = tune([m.predict_proba(sc.transform(F[v]))[:, 1] for v in subs],
                  [D[v]["t"] for v in subs], [D[v]["label"] for v in subs])
    names = causal_features(D[subs[0]])[1]
    model = {"features": names, "mean": sc.mean_.tolist(), "scale": sc.scale_.tolist(),
             "coef": m.coef_[0].tolist(), "intercept": float(m.intercept_[0]),
             "onset_rule": {"prob_threshold": thr, "consecutive_epochs": k, "epoch_seconds": EP},
             "note": "p(잠) = sigmoid(intercept + sum(coef * (x-mean)/scale)). 연속 k epoch 동안 p>=threshold 이면 그 첫 epoch 을 잠든 시점으로."}
    json.dump(model, open(os.path.join(out_dir, "model.json"), "w"), ensure_ascii=False, indent=1)
    res["final_model"] = model

    # ---------- 미리보기용 데모 데이터 ----------
    demo = []
    for r in out_rt:
        d = D[r["subject"]]
        m_ = d["t"] >= -30 * 60
        demo.append({
            "id": r["subject"], "thr": r["thr"], "k": r["k"],
            "true_onset": r["true_onset_min"], "detected_onset": r["detected_onset_min"],
            "confirmed_at": r["confirmed_at_min"],
            "t0": float(d["t"][m_][0] / 60),
            "act": np.round(np.nan_to_num(d["act"][m_]), 2).tolist(),
            "hr": [None if not np.isfinite(v) else round(float(v), 1) for v in d["hr"][m_]],
            "p": np.round(r["score"][m_], 3).tolist(),
            "label": d["label"][m_].astype(int).tolist(),
        })
    json.dump(demo, open(os.path.join(out_dir, "demo.json"), "w"))
    json.dump(res, open(os.path.join(out_dir, "results.json"), "w"), ensure_ascii=False, indent=1, default=str)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
