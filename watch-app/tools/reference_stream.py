"""Swift 코드(SleepOnsetCore)를 한 줄씩 옮긴 파이썬 판. 샘플을 하나씩 넣는 스트리밍 방식.

배치 학습 코드(pipeline.py)와 같은 결과가 나오는지 verify_stream.py 가 확인한다.
상태는 dict 로 저장·복원할 수 있다 (워치에서 백그라운드 새로고침 사이에 저장하는 것과 같음).
"""
import math

from pipeline import SOS, ZI

FS = 32.0
PER = 960
GAP_S = 5.0


class ActivityCounter:
    def __init__(self, start):
        self.start = start
        self.next_grid = 0          # 다음에 만들 격자점 번호
        self.prev = None            # (t, x, y, z)
        self.z = None               # [axis][section][2]
        self.sum_mag = 0.0
        self.non_gap = 0
        self.count = 0

    def state(self):
        return dict(self.__dict__)

    @classmethod
    def restore(cls, st):
        o = cls.__new__(cls)
        o.__dict__.update({k: (list(v) if isinstance(v, tuple) else v) for k, v in st.items()})
        return o

    def _filter(self, axis, x):
        z = self.z[axis]
        for s in range(len(SOS)):
            b0, b1, b2, _a0, a1, a2 = SOS[s]
            y = b0 * x + z[s][0]
            z[s][0] = b1 * x - a1 * y + z[s][1]
            z[s][1] = b2 * x - a2 * y
            x = y
        return x

    def _emit_grid(self, v, near, out):
        if self.z is None:
            self.z = [[[ZI[s][0] * v[a], ZI[s][1] * v[a]] for s in range(len(SOS))] for a in range(3)]
        f = [self._filter(a, v[a]) for a in range(3)]
        gap = near > GAP_S
        if not gap:
            self.sum_mag += math.sqrt(f[0] * f[0] + f[1] * f[1] + f[2] * f[2])
            self.non_gap += 1
        self.count += 1
        self.next_grid += 1
        if self.count == PER:
            out.append((self.sum_mag / FS, self.non_gap / PER > 0.5))
            self.sum_mag, self.non_gap, self.count = 0.0, 0, 0

    def feed(self, t, x, y, z):
        """샘플 하나를 넣고, 이번에 완성된 epoch 목록 [(활동량, 유효)] 을 돌려준다."""
        out = []
        if t < self.start:
            return out
        if self.prev is None:
            while True:
                g = self.start + self.next_grid / FS
                if g > t:
                    break
                self._emit_grid((x, y, z), t - g, out)
            self.prev = (t, x, y, z)
            return out
        pt, px, py, pz = self.prev
        if t <= pt:
            return out
        while True:
            g = self.start + self.next_grid / FS
            if g > t:
                break
            v = tuple((c1 - c0) / (t - pt) * (g - pt) + c0 for c0, c1 in ((px, x), (py, y), (pz, z)))
            self._emit_grid(v, min(g - pt, t - g), out)
        self.prev = (t, x, y, z)
        return out


class OnsetDetector:
    def __init__(self, model):
        self.model = model
        self.la = []        # 최근 30 epoch 의 log1p(활동량) (무효면 0)
        self.n = 0          # 지금까지 받은 epoch 수
        self.run = 0
        self.onset = None   # 잠든 epoch 번호
        self.confirmed = None
        self.probs = []

    def state(self):
        d = dict(self.__dict__)
        d.pop("model")
        return d

    @classmethod
    def restore(cls, model, st):
        o = cls(model)
        o.__dict__.update(st)
        return o

    def push(self, act, valid):
        la = math.log1p(act) if valid else 0.0
        self.la.append(la)
        if len(self.la) > 30:
            self.la.pop(0)
        w = self.la
        last10, last20 = w[-10:], w[-20:]
        x = [sum(last10) / len(last10), sum(w) / len(w), max(last20),
             sum(1.0 for v in last20 if v < self.model["still_threshold"]) / len(last20)]
        s = self.model["intercept"]
        for i in range(4):
            s += self.model["coef"][i] * (x[i] - self.model["mean"][i]) / self.model["scale"][i]
        p = 1.0 / (1.0 + math.exp(-s))
        self.probs.append(p)
        rule = self.model["onset_rule"]
        i = self.n
        self.n += 1
        if self.onset is None:
            if i >= rule["warmup_epochs"] and p >= rule["prob_threshold"] and valid:
                self.run += 1
            else:
                self.run = 0
            if self.run >= rule["consecutive_epochs"]:
                self.onset = i - rule["consecutive_epochs"] + 1
                self.confirmed = i
        return p
