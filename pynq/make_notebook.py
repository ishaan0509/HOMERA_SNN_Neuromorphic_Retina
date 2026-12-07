"""Generates pynq/board/homera_pynq.ipynb (run on the PC; the notebook runs on the PYNQ-Z2)."""
import nbformat as nbf

md, code = nbf.v4.new_markdown_cell, nbf.v4.new_code_cell
cells = []

cells.append(md("""# HOMERA on PYNQ-Z2
**HOMEostatic Retina with Asymmetric ON/OFF pathways** running in the FPGA fabric of the Zynq-7020.

Frames go from the ARM's memory to the retina through **AXI DMA**; ON/OFF spikes come back the same way.
A Python **software twin** (the bit-exact golden model) checks every frame.

Run the cells from top to bottom (**Shift + Enter**).

| Section | What it does |
|---|---|
| 1 | Load the overlay (`homera.bit` + `homera.hwh`) |
| 2 | **Golden test** - 40 frames, every spike compared with the Python model |
| 3 | **Live demo** - choose an image, change light/noise, switch self-regulation on/off |
| 4 | Spike-rate and threshold plot |
| 5 | **Speed test** - frames per second in hardware vs Python on the ARM |
| 6 | Save results (PNG, NPZ, CSV) |"""))

cells.append(md("## 1. Load the overlay"))
cells.append(code("""import time, io, csv
import numpy as np
from PIL import Image
from homera_driver import HomeraFPGA, unpack, NOUT
from homera_model import Homera, Params
import stimuli

P = dict(W=128, H=128, TH_FIX=40, TH_INIT=40, R_MIN=300, R_MAX=900)   # same as homera_axis.v
h = HomeraFPGA("homera.bit")
print("HOMERA overlay loaded, ID register OK")
print("status after reset:", h.status())"""))

cells.append(md("""## 2. Golden test (the key hardware evidence)
Sends the same 40-frame cat video used in simulation (dimming, noise, low contrast, switch changes, a mid-run clear)
and compares **every spike and every threshold** with `golden/expected.txt` from the Python model."""))
cells.append(code("""def load_golden(d="golden"):
    px = np.array([int(l, 16) for l in open(f"{d}/input.hex")], np.uint8).reshape(-1, 128, 128)
    ctrl = [int(l, 16) for l in open(f"{d}/ctrl.hex")]
    exp = {}
    for line in open(f"{d}/expected.txt"):
        p = line.split()
        if not p or p[0] == "P":
            continue
        e = exp.setdefault(int(p[1]), dict(on=np.zeros((128, 128), bool), off=np.zeros((128, 128), bool)))
        if p[0] == "S":
            x, y, on, off = map(int, p[2:]); e["on"][y, x] = on; e["off"][y, x] = off
        else:
            e["th_on"], e["th_off"], e["n_on"], e["n_off"] = map(int, p[2:])
    return px, ctrl, exp

px, ctrl, exp = load_golden()
h.reset()
fails, t0 = 0, time.time()
for f in range(len(px)):
    c = ctrl[f]
    r = h.frame(px[f], adapt=c & 1, split=(c >> 1) & 1, clear=(c >> 2) & 1)
    e = exp[f]
    ok = (all(r[k] == e[k] for k in ("th_on", "th_off", "n_on", "n_off"))
          and np.array_equal(r["on"], e["on"]) and np.array_equal(r["off"], e["off"]))
    if not ok:
        fails += 1
        print(f"frame {f}: FAIL  board th={r['th_on']}/{r['th_off']} n={r['n_on']}/{r['n_off']}  "
              f"model th={e['th_on']}/{e['th_off']} n={e['n_on']}/{e['n_off']}")
nsp = sum(int((e["on"] | e["off"]).sum()) for e in exp.values())
print(f"{len(px)} frames, {nsp} spiking pixels checked in {time.time() - t0:.1f} s")
print("GOLDEN TEST:", "PASS - all frames bit-exact with the Python model" if fails == 0 else f"FAIL - {fails} frame(s) differ")"""))

cells.append(md("""## 3. Live demo
Pick an image, set brightness / contrast / noise, tick or untick **Adapt** (HOMERA self-regulation) and **Split** (separate ON/OFF thresholds), then press **Run**.
Left: input sent to the FPGA. Middle: FPGA spikes (green ON, red OFF). Right: software twin. They must be identical."""))
cells.append(code("""import ipywidgets as wd
from IPython.display import display

JIT = [(0, 0), (1, 0), (2, 1), (1, 2), (0, 1)]
digits = np.load("data/mnist_small.npz")["x"]

def digit_scene(i):
    d = Image.fromarray(digits[i]).resize((112, 112), Image.BILINEAR)
    s = np.zeros((136, 136)); s[12:124, 12:124] = np.asarray(d, float) / 255
    return s

def shapes_scene():
    yy, xx = np.mgrid[0:136, 0:136]
    s = np.zeros((136, 136))
    s[((xx - 45) ** 2 + (yy - 45) ** 2) < 25 ** 2] = 1.0
    s[80:120, 70:125] = 0.7; s[20:60, 90:100] = 0.5
    return s

def scene_of(name):
    if name == "Cat":    return stimuli.cat_image(128)
    if name == "Shapes": return shapes_scene()
    return digit_scene(np.random.randint(len(digits)))

def render_frame(scene, t, jitter, bright, contrast, noise, rng):
    dx, dy = JIT[t % len(JIT)] if jitter else (0, 0)
    crop = scene[4 + dy:4 + dy + 128, 4 + dx:4 + dx + 128][None]
    return stimuli.render(crop, bright / 100, contrast / 100, noise, rng)[0]

def spikes_rgb(on, off):
    rgb = np.full((128, 128, 3), 18, np.uint8)
    rgb[on] = (40, 255, 40); rgb[off] = (255, 50, 50); rgb[on & off] = (255, 255, 0)
    return rgb

def compose(img, on, off, ton, toff):
    gap = np.full((128, 4, 3), 255, np.uint8)
    row = np.concatenate([np.repeat(img[..., None], 3, 2), gap, spikes_rgb(on, off), gap, spikes_rgb(ton, toff)], 1)
    im = Image.fromarray(row).resize((row.shape[1] * 2, 256), Image.NEAREST)
    buf = io.BytesIO(); im.save(buf, "PNG"); return buf.getvalue(), im

# ---- state shared by the demo ----
state = dict(t=0, twin=Homera(Params(**P), 1), hist=[], last=None, scene=scene_of("Cat"))
rng = np.random.default_rng()

def reset_all():
    h.reset(); state["twin"] = Homera(Params(**P), 1); state["hist"].clear(); state["t"] = 0
    state["hw_frames"] = h.status()["frames"]
    if "counter" in globals(): counter.update(n=0, ok=0)

def ensure_in_sync():
    # Other cells (golden test, speed test) also drive the FPGA. If the hardware
    # has processed frames the twin has not seen, restart both from the same state.
    if h.status()["frames"] != state.get("hw_frames"):
        print("FPGA was used by another cell - resetting the retina and its twin so they start equal")
        reset_all()

def run_demo(n, scene=None, jitter=True, bright=100, contrast=100, noise=4, adapt=1, split=1, clear=0, show=None):
    if scene is not None:
        state["scene"] = scene
    ensure_in_sync()
    for i in range(n):
        img = render_frame(state["scene"], state["t"], jitter, bright, contrast, noise, rng)
        c = clear if i == 0 else 0
        t0 = time.time()
        r = h.frame(img, adapt, split, c)
        dt = time.time() - t0
        tw = state["twin"].step(img[None], adapt=adapt, split=split, clear=c)
        match = (np.array_equal(r["on"], tw["on"][0]) and np.array_equal(r["off"], tw["off"][0])
                 and r["th_on"] == tw["th_on"][0] and r["th_off"] == tw["th_off"][0])
        state["hist"].append(dict(frame=state["t"], th_on=r["th_on"], th_off=r["th_off"], n_on=r["n_on"],
                                  n_off=r["n_off"], adapt=adapt, split=split, bright=bright, contrast=contrast,
                                  noise=noise, match=match, ms=dt * 1000))
        state["hw_frames"] = r["frames"]
        state["last"] = (img, r, tw)
        state["t"] += 1
        if show is not None:
            show(img, r, tw, match)
    return state["hist"][-1] if state["hist"] else None

# ---- widgets ----
w_scene = wd.Dropdown(options=["Cat", "MNIST digit", "Shapes"], value="Cat", description="Image")
w_b = wd.IntSlider(100, 5, 100, description="Brightness %")
w_c = wd.IntSlider(100, 10, 100, description="Contrast %")
w_n = wd.IntSlider(4, 0, 40, description="Noise sigma")
w_j = wd.Checkbox(True, description="Jitter (microsaccades)")
w_a = wd.Checkbox(True, description="Adapt (HOMERA)")
w_s = wd.Checkbox(True, description="Split ON/OFF")
w_k = wd.IntSlider(30, 1, 300, description="Frames")
b_run, b_reset, b_clear = wd.Button(description="Run", button_style="success"), wd.Button(description="Reset retina"), wd.Button(description="Clear + run")
presets = {"Normal": (100, 100, 4), "Dim": (30, 100, 4), "Low contrast": (100, 35, 4), "Noisy": (100, 100, 20), "Dim+noisy": (40, 100, 12)}
b_pre = [wd.Button(description=k, layout=wd.Layout(width="110px")) for k in presets]
w_img = wd.Image(format="png")
w_lab = wd.HTML()
counter = dict(n=0, ok=0)

def show(img, r, tw, match):
    counter["n"] += 1; counter["ok"] += match
    w_img.value, _ = compose(img, r["on"], r["off"], tw["on"][0], tw["off"][0])
    w_lab.value = (f"<b>frame {state['t']}</b> &nbsp; th_on={r['th_on']} th_off={r['th_off']} &nbsp; "
                   f"spikes ON {r['n_on']} OFF {r['n_off']} &nbsp; "
                   f"<b style='color:{'green' if match else 'red'}'>bit-exact {counter['ok']}/{counter['n']}</b>")

def on_scene(change): state["scene"] = scene_of(change["new"])
def go(clear=0):
    run_demo(w_k.value, None, w_j.value, w_b.value, w_c.value, w_n.value, int(w_a.value), int(w_s.value), clear, show)
w_scene.observe(on_scene, names="value")
b_run.on_click(lambda b: go(0))
b_clear.on_click(lambda b: go(1))
b_reset.on_click(lambda b: (reset_all(), w_lab.__setattr__("value", "retina reset")))
for b in b_pre:
    b.on_click(lambda btn: [setattr(w, "value", v) for w, v in zip((w_b, w_c, w_n), presets[btn.description])])

display(wd.VBox([wd.HBox([w_scene, w_j]), wd.HBox(b_pre), wd.HBox([w_b, w_c, w_n]),
                 wd.HBox([w_a, w_s, w_k]), wd.HBox([b_run, b_clear, b_reset]),
                 wd.HTML("<b>input &nbsp;|&nbsp; FPGA spikes &nbsp;|&nbsp; software twin</b>"), w_img, w_lab]))
reset_all()
go(0)     # a first run so something is on screen"""))

cells.append(md("""**Try this:** press **Dim**, untick **Adapt**, Run - the spikes almost vanish (fixed threshold).
Tick **Adapt** again, Run - within a few frames the edges come back. Then **Noisy** with and without Adapt."""))

cells.append(md("## 4. Spike rate and thresholds over the runs above"))
cells.append(code("""import matplotlib.pyplot as plt
hist = state["hist"]
if hist:
    t = np.arange(len(hist))
    fig, ax = plt.subplots(2, 1, figsize=(10, 5), sharex=True)
    ax[0].plot(t, [x["n_on"] + x["n_off"] for x in hist], color="#2a5db0")
    ax[0].axhspan(2 * P["R_MIN"], 2 * P["R_MAX"], color="#c44e52", alpha=0.08, label="target band (ON+OFF)")
    ax[0].set_ylabel("spikes / frame"); ax[0].set_yscale("symlog", linthresh=10); ax[0].legend(loc="upper right")
    ax[1].plot(t, [x["th_on"] for x in hist], color="#2ca02c", label="th_on")
    ax[1].plot(t, [x["th_off"] for x in hist], color="#d62728", label="th_off")
    ax[1].set_ylabel("threshold"); ax[1].set_xlabel("frame (all runs)"); ax[1].legend(loc="upper right")
    for i, x in enumerate(hist):
        if not x["adapt"]:
            ax[0].axvspan(i - 0.5, i + 0.5, color="#999999", alpha=0.15, lw=0)
    ax[0].set_title("grey = adapt off")
    plt.tight_layout(); plt.show()
    print(f"bit-exact frames: {sum(x['match'] for x in hist)}/{len(hist)}")"""))

cells.append(md("""## 5. Speed test
* **Hardware**: 64 frames in one DMA transfer (the retina handles 1 pixel per clock at 50 MHz, so the ceiling is about 3,000 frames/s).
* **Frame by frame from Python**: includes Python and DMA set-up overhead per frame.
* **Python model on the ARM**: the same computation in software, for comparison."""))
cells.append(code("""rng2 = np.random.default_rng(1)
scene = stimuli.cat_image(128)
frames = np.stack([render_frame(scene, t, True, 100, 100, 4, rng2) for t in range(64)])

h.reset()
t0 = time.time(); res = h.batch(frames); dt_batch = time.time() - t0

m = Homera(Params(**P), 1)
t0 = time.time()
exact = True
for i, f in enumerate(frames):
    tw = m.step(f[None])
    on, off = unpack(res[i])
    exact &= np.array_equal(on, tw["on"][0]) and np.array_equal(off, tw["off"][0])
dt_py = time.time() - t0

h.reset()
t0 = time.time()
for f in frames:
    h.frame(f)
dt_single = time.time() - t0

print(f"FPGA, 64 frames in one DMA transfer : {64 / dt_batch:8.0f} frames/s  ({dt_batch / 64 * 1e3:6.2f} ms/frame)")
print(f"FPGA, frame by frame from Python    : {64 / dt_single:8.0f} frames/s  ({dt_single / 64 * 1e3:6.2f} ms/frame)")
print(f"Python model on the ARM Cortex-A9   : {64 / dt_py:8.1f} frames/s  ({dt_py / 64 * 1e3:6.2f} ms/frame)")
print(f"speed-up of FPGA (batch) over ARM software: {dt_py / dt_batch:.0f}x")
print("batch output bit-exact with the model:", exact)"""))

cells.append(md("## 6. Save results"))
cells.append(code("""import os
os.makedirs("results", exist_ok=True)
stamp = time.strftime("%Y%m%d_%H%M%S")
if state["last"] is not None:
    img, r, tw = state["last"]
    _, im = compose(img, r["on"], r["off"], tw["on"][0], tw["off"][0])
    im.save(f"results/homera_{stamp}.png")
    np.savez_compressed(f"results/homera_{stamp}.npz", input=img, on=r["on"], off=r["off"])
if state["hist"]:
    with open(f"results/homera_{stamp}.csv", "w", newline="") as fh:
        wr = csv.DictWriter(fh, fieldnames=list(state["hist"][0].keys()))
        wr.writeheader(); wr.writerows(state["hist"])
print("saved to results/:", sorted(os.listdir("results"))[-3:])"""))

nb = nbf.v4.new_notebook()
nb["cells"] = cells
nb["metadata"]["kernelspec"] = {"name": "python3", "display_name": "Python 3 (ipykernel)", "language": "python"}
nbf.write(nb, "board/homera_pynq.ipynb")
print("written board/homera_pynq.ipynb with", len(cells), "cells")
