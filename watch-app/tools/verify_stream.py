"""스트리밍 판(reference_stream.py)이 배치 학습 코드(pipeline.py)와 같은 결과인지 31명 전원으로 확인.
샘플은 무작위 크기 조각으로 넣고, 조각 사이마다 상태를 JSON 으로 저장·복원한다 (워치의 15분 확인과 같음).

사용: python3 -I verify_stream.py <sleep-accel 폴더> <model_motion.json>
"""
import json
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pipeline import EPOCH, detect, epoch_activity, features, prob  # noqa: E402
from reference_stream import ActivityCounter, OnsetDetector  # noqa: E402


def main(data_dir, model_path, only=None):
    model = json.load(open(model_path))
    r = model["onset_rule"]
    rng = np.random.default_rng(0)
    subs = sorted(f.split("_")[0] for f in os.listdir(os.path.join(data_dir, "labels")))
    if only:
        subs = [s for s in subs if s in only.split(",")]
    worst_act = worst_p = 0.0
    same = 0
    for sid in subs:
        lab = np.loadtxt(os.path.join(data_dir, "labels", f"{sid}_labeled_sleep.txt"))
        mot = np.loadtxt(os.path.join(data_dir, "motion", f"{sid}_acceleration.txt"))
        mot = mot[np.argsort(mot[:, 0], kind="stable")]
        _, idx = np.unique(mot[:, 0], return_index=True)
        mot = mot[idx]
        mot = mot[(mot[:, 0] >= 0) & (mot[:, 0] <= lab[-1, 0] + EPOCH + 1)]
        # 배치
        act, valid = epoch_activity(mot[:, 0], mot[:, 1:4], 0.0)
        p = prob(features(act, valid), model)
        on, conf = detect(p, valid, r["prob_threshold"], r["consecutive_epochs"], r["warmup_epochs"])
        # 스트리밍 (조각마다 JSON 저장·복원)
        ac_state, od_state = ActivityCounter(0.0).state(), OnsetDetector(model).state()
        acts, vals = [], []
        i = 0
        while i < len(mot):
            j = min(len(mot), i + int(rng.integers(500, 60000)))
            ac = ActivityCounter.restore(json.loads(json.dumps(ac_state)))
            od = OnsetDetector.restore(model, json.loads(json.dumps(od_state)))
            for t, x, y, z in mot[i:j].tolist():
                for a, v in ac.feed(t, x, y, z):
                    acts.append(a); vals.append(v)
                    od.push(a, v)
            ac_state, od_state = ac.state(), od.state()
            i = j
        acts = np.array(acts)
        assert len(acts) == len(act), (sid, len(acts), len(act))
        assert (np.array(vals) == valid).all(), sid
        da = float(np.max(np.abs(acts - act)))
        dp = float(np.max(np.abs(np.array(od_state["probs"]) - p)))
        worst_act, worst_p = max(worst_act, da), max(worst_p, dp)
        ok = od_state["onset"] == on and od_state["confirmed"] == conf
        same += ok
        print(sid, "epochs", len(act), "act diff %.2e" % da, "p diff %.2e" % dp, "onset", on, od_state["onset"], "OK" if ok else "DIFF", flush=True)
    print(f"same onset {same}/{len(subs)}, max act diff {worst_act:.2e}, max p diff {worst_p:.2e}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else None)
