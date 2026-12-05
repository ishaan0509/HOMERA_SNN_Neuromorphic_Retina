"""Generate golden test vectors for the HOMERA testbenches.

    python gen_vectors.py            -> writes sim_data/t32/ and sim_data/t128/

Each test folder gets:
  input.hex     one pixel per line (2 hex digits), frames in raster order
  ctrl.hex      one line per frame: bit0 = sw_adapt, bit1 = sw_split, bit2 = clear
  expected.txt  what the RTL must print, computed by the golden model
  params.txt    the parameter values (the testbench prints the same line)
"""
import os
import numpy as np
from homera_model import Homera, Params
import stimuli

ROOT = os.path.dirname(os.path.abspath(__file__))

# Parameters shared with the testbench wrappers (tb_homera_32.v / tb_homera_128.v)
TESTS = {
    "t32":  Params(W=32, H=32, TH_FIX=25, TH_INIT=25, R_MIN=35, R_MAX=70),
    "t128": Params(W=128, H=128, TH_FIX=40, TH_INIT=40, R_MIN=300, R_MAX=900),
}
PKEYS = ["W", "H", "F", "K", "LEAK_ON", "LEAK_OFF", "TH_FIX", "TH_INIT",
         "TH_MIN", "TH_MAX", "R_MIN", "R_MAX", "VMAX"]


def param_line(p, nfr):
    return "P " + " ".join(str(getattr(p, k)) for k in PKEYS) + f" {nfr}"


def schedule_t32():
    """12 MNIST digits x 7 frames, changing conditions and switches, then 6
    frames of full-range random noise (stress test). Returns frames, ctrl."""
    x, _, _, _ = stimuli.load_mnist()
    rng = np.random.default_rng(7)
    frames, ctrl = [], []
    plan = [  # (condition, adapt, split)
        ("normal", 1, 1), ("normal", 1, 1), ("dim", 1, 1), ("dim", 1, 1),
        ("dim", 0, 1), ("noisy", 1, 1), ("noisy", 1, 0), ("noisy", 0, 0),
        ("low_contrast", 1, 0), ("low_contrast", 1, 1), ("dim_noisy", 1, 1), ("normal", 1, 1)]
    for i, (cond, a, s) in enumerate(plan):
        for k, f in enumerate(stimuli.mnist_sample_frames(x[i:i + 1], cond, rng)):
            frames.append(f[0])
            clear = 1 if (k == 0 and i % 3 == 0) else 0   # some digits keep state
            ctrl.append(a | (s << 1) | (clear << 2))
    for j in range(6):
        frames.append(rng.integers(0, 256, (32, 32), dtype=np.uint8))
        ctrl.append(1 | (1 << 1))
    return frames, ctrl


def schedule_t128():
    """Cat video: jitter under normal, dim, noisy, low-contrast; switch changes."""
    jit = [(0, 0), (1, 0), (2, 1), (1, 2), (0, 1)]
    sched, ctrl = [], []
    plan = [("normal", 1, 1, 8), ("dim", 1, 1, 10), ("dim", 0, 1, 4),
            ("noisy", 1, 1, 8), ("noisy", 1, 0, 4), ("low_contrast", 1, 1, 6)]
    t = 0
    for cond, a, s, n in plan:
        for _ in range(n):
            dx, dy = jit[t % len(jit)]
            sched.append((cond, dx, dy))
            ctrl.append(a | (s << 1) | ((1 if t == 26 else 0) << 2))  # one mid-run clear
            t += 1
    frames, _ = stimuli.cat_video(sched, 128, seed=3)
    return [f[0] for f in frames], ctrl


def run_model(p, frames, ctrl):
    m = Homera(p, 1)
    lines = []
    for f_i, (img, c) in enumerate(zip(frames, ctrl)):
        r = m.step(img[None], adapt=c & 1, split=(c >> 1) & 1, clear=(c >> 2) & 1)
        ys, xs = np.nonzero(r["on"][0] | r["off"][0])
        for yy, xx in zip(ys, xs):
            lines.append(f"S {f_i} {xx} {yy} {int(r['on'][0, yy, xx])} {int(r['off'][0, yy, xx])}")
        lines.append(f"T {f_i} {r['th_on'][0]} {r['th_off'][0]} {r['n_on'][0]} {r['n_off'][0]}")
    return lines


def write_test(name, p, frames, ctrl):
    d = os.path.join(ROOT, "sim_data", name)
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, "input.hex"), "w", newline="\n") as fh:
        for img in frames:
            fh.write("".join(f"{v:02x}\n" for v in img.ravel()))
    with open(os.path.join(d, "ctrl.hex"), "w", newline="\n") as fh:
        fh.write("".join(f"{c:x}\n" for c in ctrl))
    lines = [param_line(p, len(frames))] + run_model(p, frames, ctrl)
    with open(os.path.join(d, "expected.txt"), "w", newline="\n") as fh:
        fh.write("\n".join(lines) + "\n")
    with open(os.path.join(d, "params.txt"), "w", newline="\n") as fh:
        fh.write(lines[0] + "\n")
    nsp = sum(l.startswith("S") for l in lines)
    print(f"{name}: {len(frames)} frames of {p.W}x{p.H}, {nsp} spikes -> {d}")


if __name__ == "__main__":
    write_test("t32", TESTS["t32"], *schedule_t32())
    write_test("t128", TESTS["t128"], *schedule_t128())
