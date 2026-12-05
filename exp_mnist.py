"""Experiment 3: does self-regulation keep a downstream classifier accurate when the
lighting changes?  Readout is trained ONLY on 'normal' conditions, then tested on
all conditions.  Each condition is a continuous stream of digits (the controller
keeps its state across digits); the first WARM digits of each stream are not scored.
"""
import sys, json, time, os, warnings
warnings.filterwarnings("ignore")
import numpy as np
from sklearn.linear_model import LogisticRegression
from homera_model import Homera, Params
from stimuli import CONDITIONS, load_mnist, mnist_sample_frames

B = 250        # parallel streams
WARM = 10      # unscored digits per stream (controller settling)


def features(model, digits, cond, rng, sw, filler):
    """Stream b receives WARM filler digits, then digits[b*per:(b+1)*per].
    Returns (N, 512) spike-count features (row i = digit i) and mean spikes/frame."""
    N = len(digits)
    per = N // B
    feats = np.zeros((B, per, 512), np.float32)
    rates = []
    for s in range(-WARM, per):
        d = filler[(np.arange(B) * WARM + s) % len(filler)] if s < 0 else digits[np.arange(B) * per + s]
        fr = mnist_sample_frames(d, cond, rng)
        acc = np.zeros((B, 2, 32, 32), np.float32)
        for k, f in enumerate(fr):
            r = model.step(f, clear=(k == 0), **sw)
            acc[:, 0] += r["on"]
            acc[:, 1] += r["off"]
            if k > 0 and s >= 0:
                rates.append((r["n_on"] + r["n_off"]).mean())
        if s >= 0:
            feats[:, s] = acc.reshape(B, 2, 16, 2, 16, 2).sum((3, 5)).reshape(B, -1)
    return feats.reshape(B * per, -1), float(np.mean(rates))


def run_mode(p, sw, x, y, xt, yt, ntr, nte, seed=0):
    rng = np.random.default_rng(seed)
    filler = x[-5000:]
    ftr, _ = features(Homera(p, B), x[:ntr], "normal", rng, sw, filler)
    clf = LogisticRegression(max_iter=2000, C=0.05)
    clf.fit(np.log1p(ftr), y[:ntr])
    res = {}
    for cond in CONDITIONS:
        fte, rate = features(Homera(p, B), xt[:nte], cond, rng, sw, filler)
        res[cond] = (round(100 * clf.score(np.log1p(fte), yt[:nte]), 1), round(rate, 1))
    return res


if __name__ == "__main__":
    x, y, xt, yt = load_mnist()
    ntr = int(sys.argv[1]) if len(sys.argv) > 1 else 12000
    nte = int(sys.argv[2]) if len(sys.argv) > 2 else 6000
    seeds = [0, 1, 2]
    base = dict(W=32, H=32, R_MIN=35, R_MAX=70, TH_INIT=25)
    modes = {}
    for th in [10, 15, 20, 25, 30, 40]:
        modes[f"Fixed th={th}"] = (Params(**base, TH_FIX=th), dict(adapt=0, split=1))
    modes["Adaptive, shared, sym leak"] = (Params(**base, LEAK_OFF=2), dict(adapt=1, split=0))
    modes["Adaptive, shared, asym leak"] = (Params(**base), dict(adapt=1, split=0))
    modes["Adaptive, split, sym leak"] = (Params(**base, LEAK_OFF=2), dict(adapt=1, split=1))
    modes["HOMERA (split, asym leak)"] = (Params(**base), dict(adapt=1, split=1))
    out = {}
    for name, (p, sw) in modes.items():
        t = time.time()
        runs = [run_mode(p, sw, x, y, xt, yt, ntr, nte, seed=s) for s in seeds]
        out[name] = {c: dict(acc_mean=float(np.mean([r[c][0] for r in runs])),
                             acc_std=float(np.std([r[c][0] for r in runs])),
                             rate=float(np.mean([r[c][1] for r in runs]))) for c in CONDITIONS}
        print(f"{name:28s}", "  ".join(f"{c}:{v['acc_mean']:5.1f}+-{v['acc_std']:.1f}({v['rate']:4.0f})"
              for c, v in out[name].items()), f"[{time.time()-t:.0f}s]", flush=True)
        json.dump(dict(ntr=ntr, nte=nte, seeds=seeds, base=base, results=out),
                  open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "results", "exp_mnist.json"), "w"), indent=1)
