"""Experiments 1 and 2 on a 128x128 cat video (jitter = microsaccades):
  1. Does the spike rate stay in range when lighting and noise change?
  2. Are the spikes on real edges?  (precision / recall against a noise-free
     ground truth made from the same scene under normal lighting)
Writes results/exp_video.json and figures in results/.
"""
import json, os
import numpy as np
from scipy.ndimage import binary_dilation
from homera_model import Homera, Params
from stimuli import cat_video

ROOT = os.path.dirname(os.path.abspath(__file__))
RES = os.path.join(ROOT, "results")
JIT = [(0, 0), (1, 0), (2, 1), (1, 2), (0, 1)]
PHASES = [("normal", 30), ("dim", 30), ("normal", 20), ("noisy", 30),
          ("low_contrast", 30), ("dim_noisy", 30)]
BASE = dict(W=128, H=128, TH_INIT=40, R_MIN=300, R_MAX=900)
SETTLE = 10            # first frames of each phase are not scored


def schedule():
    s, ph = [], []
    for cond, n in PHASES:
        for i in range(n):
            s.append((cond, *JIT[len(s) % len(JIT)]))
            ph.append(cond)
    return s, ph


REF_TH = 20


def ground_truth(clean):
    """Reference = spikes of the same retina on the noise-free, normally lit
    video (fixed threshold REF_TH).  A spike is 'real' if a reference spike is
    within 1 pixel; a reference spike is 'recovered' if any spike is within 1 pixel."""
    m = Homera(Params(**BASE, TH_FIX=REF_TH), 1)
    ref = []
    for f in clean:
        r = m.step(f, adapt=0)
        ref.append(r["on"][0] | r["off"][0])
    return [binary_dilation(x, iterations=1) for x in ref], ref


def run(p, sw, frames):
    m = Homera(p, 1)
    out = []
    for f in frames:
        r = m.step(f, **sw)
        out.append((r["on"][0], r["off"][0], int(r["th_on_used"][0]), int(r["th_off_used"][0])))
    return out


def score(out, sig, strong, ph):
    res = {}
    for cond in dict(PHASES):
        idx = [t for t in range(1, len(ph)) if ph[t] == cond]
        # skip the first SETTLE frames of every block of this condition
        idx = [t for t in idx if ph[t - min(SETTLE, t)] == cond and all(ph[t - j] == cond for j in range(SETTLE))]
        tp = fp = hit = need = n = 0
        for t in idx:
            spk = out[t][0] | out[t][1]
            n += spk.sum()
            tp += (spk & sig[t]).sum()           # sig = dilated reference
            fp += (spk & ~sig[t]).sum()
            near = binary_dilation(spk, iterations=1)
            hit += (strong[t] & near).sum()      # strong = reference spikes
            need += strong[t].sum()
        P = tp / max(tp + fp, 1)
        R = hit / max(need, 1)
        res[cond] = dict(rate=float(n / len(idx)), precision=float(100 * P), recall=float(100 * R),
                         f1=float(100 * 2 * P * R / max(P + R, 1e-9)))
    return res


def main():
    os.makedirs(RES, exist_ok=True)
    sched, ph = schedule()
    frames, clean = cat_video(sched, 128, seed=11)
    sig, strong = ground_truth(clean)
    # pick the fixed threshold that is best (F1) on normal lighting - a fair baseline
    sweep = {}
    for th in [20, 30, 40, 50, 60, 80]:
        o = run(Params(**BASE, TH_FIX=th), dict(adapt=0), frames)
        sweep[th] = score(o, sig, strong, ph)
    best = max(sweep, key=lambda th: sweep[th]["normal"]["f1"])
    modes = {
        f"Fixed (th={best}, tuned on normal)": (Params(**BASE, TH_FIX=best), dict(adapt=0)),
        "Adaptive shared": (Params(**BASE), dict(adapt=1, split=0)),
        "HOMERA (split ON/OFF)": (Params(**BASE), dict(adapt=1, split=1)),
    }
    results, traces = {}, {}
    for name, (p, sw) in modes.items():
        o = run(p, sw, frames)
        results[name] = score(o, sig, strong, ph)
        traces[name] = dict(rate=[int((a | b).sum()) for a, b, _, _ in o],
                            th_on=[c for _, _, c, _ in o], th_off=[d for _, _, _, d in o])
        print(f"{name:34s}", "  ".join(f"{c}: n={v['rate']:5.0f} P={v['precision']:4.1f} R={v['recall']:4.1f} F1={v['f1']:4.1f}"
                                        for c, v in results[name].items()))
    json.dump(dict(phases=PHASES, fixed_sweep=sweep, best_fixed=best, results=results, traces=traces),
              open(os.path.join(RES, "exp_video.json"), "w"), indent=1)
    plot(traces, ph, frames, modes)


def plot(traces, ph, frames, modes):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    cols = ["#888888", "#4C72B0", "#C44E52"]
    fig, ax = plt.subplots(2, 1, figsize=(10, 6), sharex=True)
    t = np.arange(len(ph))
    for (name, tr), c in zip(traces.items(), cols):
        ax[0].plot(t, tr["rate"], color=c, label=name, lw=1.4)
    hm = list(traces)[-1]
    ax[1].plot(t, traces[hm]["th_on"], color="#2CA02C", label="HOMERA th_on")
    ax[1].plot(t, traces[hm]["th_off"], color="#D62728", label="HOMERA th_off")
    ax[1].axhline(traces[list(traces)[0]]["th_on"][0], color="#888888", ls="--", label="fixed threshold")
    start = 0
    for cond, n in PHASES:
        for a in ax:
            a.axvspan(start, start + n, color="#f2f2f2" if (start // n) % 2 else "white", zorder=0)
        ax[0].text(start + n / 2, 1.02, cond.replace("_", " "), transform=ax[0].get_xaxis_transform(),
                   ha="center", fontsize=9)
        start += n
    ax[0].axhspan(2 * 300, 2 * 900, color="#C44E52", alpha=0.07, label="target band (ON+OFF)")
    ax[0].set_ylabel("spikes per frame"); ax[0].set_yscale("symlog", linthresh=10)
    ax[1].set_ylabel("threshold"); ax[1].set_xlabel("frame")
    ax[0].legend(fontsize=8, loc="upper right"); ax[1].legend(fontsize=8, loc="upper right")
    fig.tight_layout(); fig.savefig(os.path.join(RES, "fig_rate_regulation.png"), dpi=160)

    # spike images: fixed vs HOMERA in three conditions
    show = {"normal": 25, "dim": 55, "noisy": 105}
    fig, ax = plt.subplots(3, 3, figsize=(9, 9.4))
    names = [list(modes)[0], list(modes)[2]]
    outs = {n: run(*modes[n], frames) for n in names}
    for j, (cond, t) in enumerate(show.items()):
        ax[0, j].imshow(frames[t][0], cmap="gray", vmin=0, vmax=255)
        ax[0, j].set_title(f"input: {cond}", fontsize=10)
        for i, n in enumerate(names):
            on, off = outs[n][t][0], outs[n][t][1]
            rgb = np.zeros(on.shape + (3,)); rgb[on] = (0.2, 1, 0.2); rgb[off] = (1, 0.25, 0.25)
            ax[1 + i, j].imshow(rgb)
            ax[1 + i, j].set_title(f"{'Fixed' if i == 0 else 'HOMERA'}: {int(on.sum() + off.sum())} spikes", fontsize=10)
    for a in ax.ravel():
        a.axis("off")
    fig.tight_layout(); fig.savefig(os.path.join(RES, "fig_spike_images.png"), dpi=160)


if __name__ == "__main__":
    main()
