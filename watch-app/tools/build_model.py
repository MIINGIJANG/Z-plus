"""움직임 전용 모델 재학습 + 피험자 단위 교차검증(LOSO) 평가.

사용: python3 -I build_model.py <sleep-accel 폴더> <캐시 폴더> <출력 폴더>
출력: model_motion.json (워치 이식용), eval.json (평가 수치), epochs_<id>.json 일부 (테스트용)
"""
import json
import os
import sys

import numpy as np
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import roc_auc_score
from sklearn.preprocessing import StandardScaler

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pipeline import EPOCH, NAMES, detect, epoch_activity, features  # noqa: E402

SLEEP = {1, 2, 3, 4, 5}
THR = [0.5, 0.6, 0.7, 0.8, 0.85, 0.9]
KS = [4, 6, 8, 10, 14, 20]
WS = [0, 10, 20, 30]


def load_subject(data_dir, cache_dir, sid):
    cp = os.path.join(cache_dir, f"{sid}.npz")
    if os.path.exists(cp):
        return dict(np.load(cp))
    lab = np.loadtxt(os.path.join(data_dir, "labels", f"{sid}_labeled_sleep.txt"))
    mot = np.loadtxt(os.path.join(data_dir, "motion", f"{sid}_acceleration.txt"))
    mot = mot[np.argsort(mot[:, 0], kind="stable")]
    _, idx = np.unique(mot[:, 0], return_index=True)
    mot = mot[idx]
    mot = mot[mot[:, 0] <= lab[-1, 0] + EPOCH + 1]
    act, valid = epoch_activity(mot[:, 0], mot[:, 1:4], 0.0)
    n = len(act)
    label = np.full(n, -9)
    li = np.round(lab[:, 0] / EPOCH).astype(int)
    ok = (li >= 0) & (li < n)
    label[li[ok]] = lab[ok, 1].astype(int)
    d = {"act": act, "valid": valid, "label": label}
    np.savez(cp, **d)
    return d


def rows(X, d):
    m = np.isin(d["label"], [0, 1, 2, 3, 4, 5])
    return X[m], np.isin(d["label"][m], list(SLEEP)).astype(int)


def fit(Xtr, ytr):
    sc = StandardScaler().fit(Xtr)
    m = LogisticRegression(max_iter=2000, C=1.0, class_weight="balanced").fit(sc.transform(Xtr), ytr)
    return {"mean": sc.mean_.tolist(), "scale": sc.scale_.tolist(), "coef": m.coef_[0].tolist(),
            "intercept": float(m.intercept_[0])}


def predict(model, X):
    z = (X - np.array(model["mean"])) / np.array(model["scale"])
    return 1 / (1 + np.exp(-(model["intercept"] + z @ np.array(model["coef"]))))


def true_onset(lab):
    idx = np.where(np.isin(lab, list(SLEEP)))[0]
    return int(idx[0]) if len(idx) else None


def tune(ps, vs, labs):
    best = None
    for thr in THR:
        for k in KS:
            for w in WS:
                errs = []
                for p, v, l in zip(ps, vs, labs):
                    o = true_onset(l)
                    if o is None:
                        continue
                    d, _ = detect(p, v, thr, k, w)
                    errs.append(60.0 if d is None else min(abs(d - o) * EPOCH / 60, 60.0))
                e = float(np.mean(errs))
                if best is None or e < best[0]:
                    best = (e, thr, k, w)
    return best[1], best[2], best[3]


def main(data_dir, cache_dir, out_dir):
    os.makedirs(cache_dir, exist_ok=True)
    os.makedirs(out_dir, exist_ok=True)
    subs = sorted(f.split("_")[0] for f in os.listdir(os.path.join(data_dir, "labels")))
    D = {s: load_subject(data_dir, cache_dir, s) for s in subs}
    F = {s: features(D[s]["act"], D[s]["valid"]) for s in subs}
    print("loaded", len(subs), "invalid epoch %", round(100 * np.mean(np.concatenate([~D[s]["valid"] for s in subs])), 2))

    def train_on(us):
        X = np.concatenate([rows(F[u], D[u])[0] for u in us])
        y = np.concatenate([rows(F[u], D[u])[1] for u in us])
        return fit(X, y)

    out, allp, ally = [], [], []
    for s in subs:
        tr = [u for u in subs if u != s]
        inner = []
        for v in tr:
            inner.append(predict(train_on([u for u in tr if u != v]), F[v]))
        thr, k, w = tune(inner, [D[v]["valid"] for v in tr], [D[v]["label"] for v in tr])
        m = train_on(tr)
        p = predict(m, F[s])
        xr, yr = rows(p[:, None], D[s])
        allp.append(xr[:, 0]); ally.append(yr)
        o = true_onset(D[s]["label"])
        det, conf = detect(p, D[s]["valid"], thr, k, w)
        out.append({"subject": s, "thr": thr, "k": k, "warmup": w, "true_min": None if o is None else o * 0.5,
                    "det_min": None if det is None else det * 0.5,
                    "conf_min": None if conf is None else conf * 0.5 + 0.5})
        print(out[-1], flush=True)

    P, Y = np.concatenate(allp), np.concatenate(ally)
    errs = np.array([r["det_min"] - r["true_min"] for r in out if r["det_min"] is not None and r["true_min"] is not None])
    lat = np.array([r["true_min"] for r in out if r["true_min"] is not None])
    detlat = np.array([r["det_min"] for r in out if r["det_min"] is not None])
    delay = np.array([r["conf_min"] - r["det_min"] for r in out if r["det_min"] is not None])
    ev = {
        "n_subjects": len(subs),
        "epoch_auc": round(float(roc_auc_score(Y, P)), 3),
        "onset": {
            "missed": sum(r["det_min"] is None for r in out),
            "mean_abs_err_min": round(float(np.mean(np.abs(errs))), 1),
            "median_abs_err_min": round(float(np.median(np.abs(errs))), 1),
            "mean_signed_err_min": round(float(np.mean(errs)), 1),
            "within_10min_pct": round(float(np.mean(np.abs(errs) <= 10) * 100)),
            "within_20min_pct": round(float(np.mean(np.abs(errs) <= 20) * 100)),
            "worst_abs_err_min": round(float(np.max(np.abs(errs))), 1),
            "confirm_delay_min_median": round(float(np.median(delay)), 1),
            "chosen_params": sorted({(r["thr"], r["k"], r["warmup"]) for r in out}),
        },
        "sleep_latency_from_start_min": {
            "true": {"median": float(np.median(lat)), "p90": float(np.percentile(lat, 90)), "max": float(lat.max()),
                     "within_30_pct": round(float(np.mean(lat <= 30) * 100))},
            "detected": {"median": float(np.median(detlat)), "p90": float(np.percentile(detlat, 90)), "max": float(detlat.max()),
                         "within_30_pct": round(float(np.mean(detlat <= 30) * 100))},
        },
        "per_subject": out,
    }
    json.dump(ev, open(os.path.join(out_dir, "eval.json"), "w"), ensure_ascii=False, indent=1)
    print(json.dumps({k: v for k, v in ev.items() if k != "per_subject"}, ensure_ascii=False, indent=1))

    final = train_on(subs)
    thr, k, w = tune([predict(final, F[v]) for v in subs], [D[v]["valid"] for v in subs], [D[v]["label"] for v in subs])
    final.update({"features": NAMES, "still_threshold": 0.5,
                  "onset_rule": {"prob_threshold": thr, "consecutive_epochs": k, "warmup_epochs": w, "epoch_seconds": EPOCH},
                  "activity": {"fs": 32.0, "band_hz": [0.25, 3.0], "order": 4, "gap_s": 5.0, "causal": True}})
    json.dump(final, open(os.path.join(out_dir, "model_motion.json"), "w"), ensure_ascii=False, indent=1)
    print("final", final)


if __name__ == "__main__":
    import warnings
    warnings.filterwarnings("ignore")
    main(sys.argv[1], sys.argv[2], sys.argv[3])
