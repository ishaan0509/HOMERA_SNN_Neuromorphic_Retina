"""Experiment 5: how many fractional bits F does the temporal low-pass state need?
HOMERA on MNIST-jitter, one seed, smaller sets.  (Algorithm-level study: the RTL
uses F = 4 with a 14-bit state; larger F would need a wider state word.)"""
import json, os
from homera_model import Params
from exp_mnist import run_mode
from stimuli import load_mnist

ROOT = os.path.dirname(os.path.abspath(__file__))
if __name__ == "__main__":
    x, y, xt, yt = load_mnist()
    out = {}
    for F in [0, 1, 2, 3, 4, 6]:
        p = Params(W=32, H=32, R_MIN=35, R_MAX=70, TH_INIT=25, F=F)
        r = run_mode(p, dict(adapt=1, split=1), x, y, xt, yt, 8000, 4000)
        out[F] = r
        print(f"F={F}  state bits={10 + F}", "  ".join(f"{c}:{a:5.1f}%" for c, (a, _) in r.items()), flush=True)
    json.dump(out, open(os.path.join(ROOT, "results", "exp_bits.json"), "w"), indent=1)
