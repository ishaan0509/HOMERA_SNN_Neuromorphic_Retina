"""Paper figures from results/*.json  ->  results/fig_mnist_accuracy.png, fig_ablation.png"""
import json, os
import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

ROOT = os.path.dirname(os.path.abspath(__file__))
RES = os.path.join(ROOT, "results")
COND = ["normal", "dim", "low_contrast", "noisy", "dim_noisy"]
LABEL = ["Normal", "Dim (30 %)", "Low contrast", "Noisy", "Dim + noisy"]

d = json.load(open(os.path.join(RES, "exp_mnist.json")))["results"]
fixed = {k: v for k, v in d.items() if k.startswith("Fixed")}
best = max(fixed, key=lambda k: fixed[k]["normal"]["acc_mean"])

# Figure 1: accuracy per condition, best fixed vs HOMERA
show = [(best + " (best on normal)", d[best], "#8c8c8c"),
        ("HOMERA", d["HOMERA (split, asym leak)"], "#C44E52")]
fig, ax = plt.subplots(figsize=(8, 3.6))
w = 0.38
x = np.arange(len(COND))
for i, (name, r, c) in enumerate(show):
    m = [r[k]["acc_mean"] for k in COND]
    s = [r[k]["acc_std"] for k in COND]
    b = ax.bar(x + (i - 0.5) * w, m, w, yerr=s, color=c, label=name, capsize=2)
    ax.bar_label(b, fmt="%.0f", fontsize=8, padding=2)
ax.axhline(10, color="k", lw=0.6, ls=":")
ax.text(4.6, 11, "chance", fontsize=7, ha="right")
ax.set_xticks(x, LABEL); ax.set_ylabel("MNIST-jitter accuracy (%)"); ax.set_ylim(0, 100)
ax.set_title("Readout trained on normal lighting only, tested under changed conditions", fontsize=10)
ax.legend(fontsize=8, frameon=False)
fig.tight_layout(); fig.savefig(os.path.join(RES, "fig_mnist_accuracy.png"), dpi=160)

# Figure 2: ablation (which part of HOMERA helps)
abl = ["Adaptive, shared, sym leak", "Adaptive, shared, asym leak",
       "Adaptive, split, sym leak", "HOMERA (split, asym leak)"]
cols = ["#c6dbef", "#6baed6", "#fcbba1", "#C44E52"]
fig, ax = plt.subplots(figsize=(8, 3.6))
w = 0.2
for i, (name, c) in enumerate(zip(abl, cols)):
    m = [d[name][k]["acc_mean"] for k in COND[1:]]
    ax.bar(np.arange(4) + (i - 1.5) * w, m, w, color=c, label=name)
ax.set_xticks(np.arange(4), LABEL[1:]); ax.set_ylabel("accuracy (%)"); ax.set_ylim(0, 85)
ax.set_title("Ablation: shared vs split thresholds, symmetric vs asymmetric ON/OFF leak", fontsize=10)
ax.legend(fontsize=8, frameon=False, ncol=2)
fig.tight_layout(); fig.savefig(os.path.join(RES, "fig_ablation.png"), dpi=160)
print("figures written to", RES)
