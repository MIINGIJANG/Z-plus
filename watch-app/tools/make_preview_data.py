"""미리보기(웹)용 밤 데이터: 31명 각각을 처음 보는 사람으로 두고(나머지 30명으로 학습) 잠 확률과 감지 결과를 만든다.
사용: python3 -I make_preview_data.py <캐시 폴더> <출력 json>"""
import json, os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pipeline import features, detect  # noqa
from build_model import fit, rows, predict, true_onset  # noqa

cache, out = sys.argv[1], sys.argv[2]
ids = sorted(f[:-4] for f in os.listdir(cache) if f.endswith('.npz'))
D = {s: dict(np.load(os.path.join(cache, s + '.npz'))) for s in ids}
X = {s: features(D[s]['act'], D[s]['valid']) for s in ids}
res = []
for s in ids:
    Xtr = np.vstack([rows(X[o], D[o])[0] for o in ids if o != s])
    ytr = np.concatenate([rows(X[o], D[o])[1] for o in ids if o != s])
    m = fit(Xtr, ytr)
    p = predict(m, X[s])
    d = D[s]
    det, conf = detect(p, d['valid'], 0.5, 6, 10)
    lab = d['label']
    st = ''.join({0: 'W', 1: 'N', 2: 'N', 3: 'N', 4: 'N', 5: 'R'}.get(int(x), '-') for x in lab)
    # 수면검사 기록이 끝난 뒤 꼬리는 잘라낸다
    last = max(i for i, c in enumerate(st) if c != '-')
    n = last + 1
    la = np.where(d['valid'], np.log1p(d['act']), 0.0)[:n]
    res.append({'id': s, 'la': [round(float(x), 2) for x in la],
                'v': ''.join('1' if x else '0' for x in d['valid'][:n]),
                'st': st[:n], 'p': [round(float(x), 2) for x in p[:n]],
                'det': det, 'conf': conf, 'true': true_onset(lab)})
    print(s, n, det, conf, res[-1]['true'])
errs = [abs(r['det'] - r['true']) / 2 for r in res if r['det'] is not None]
print('mean abs err min', round(float(np.mean(errs)), 1), 'missed', sum(r['det'] is None for r in res))
json.dump(res, open(out, 'w'), separators=(',', ':'))
