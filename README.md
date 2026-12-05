<div align="center">

# HOMERA
### HOMEostatic Retina with Asymmetric ON/OFF pathways

**A multiplier-free FPGA silicon retina whose spiking ON and OFF neurons regulate their own thresholds on chip**

![FPGA](https://img.shields.io/badge/FPGA-Artix--7%20XC7A35T-blue)
![HDL](https://img.shields.io/badge/HDL-Verilog-orange)
![Tool](https://img.shields.io/badge/Vivado-2024.1-green)
![Verification](https://img.shields.io/badge/RTL%20vs%20Python-bit--exact-brightgreen)
![Board](https://img.shields.io/badge/Board-EDGE%20Artix--7-lightgrey)

</div>

---

## Contents
1. [What is this?](#1-what-is-this)
2. [Why: the research gap](#2-why-the-research-gap)
3. [What is new in HOMERA](#3-what-is-new-in-homera)
4. [Architecture](#4-architecture)
5. [Board system](#5-board-system-edge-artix-7)
6. [Verification](#6-verification-how-we-know-it-is-correct)
7. [Results](#7-results)
8. [Hardware cost](#8-hardware-cost)
9. [Repository layout](#9-repository-layout)
10. [Quick start](#10-quick-start)
11. [Running on the board](#11-running-on-the-edge-artix-7-board)
12. [Live app](#12-homera-live-app)
13. [Limitations and future work](#13-limitations-and-future-work)
14. [References](#14-references)

---

## 1. What is this?

Your eye works in bright sunlight and in a dim room because it keeps **re-tuning its own sensitivity**.
Most electronic "silicon retinas" don't: a pixel sends a spike when its brightness changes by more than a **fixed threshold**.
- **Dim scene:** almost no spikes, so the system goes blind.
- **Noisy scene:** a flood of spikes, so the next stage drowns in junk.

**HOMERA** is a retina on an FPGA that counts its own spikes every frame and **raises or lowers its threshold** to stay in a useful range.
It does this **separately for ON spikes** (a spot got brighter) and **OFF spikes** (a spot got darker).
The two pathways also **forget at different speeds**, as they do in real retinas.

| | |
|---|---|
| **Input** | 8-bit grayscale video, 128×128, one pixel per clock |
| **Output** | ON / OFF spikes per pixel, from leaky integrate-and-fire (LIF) neurons |
| **Arithmetic** | shifts and adds only: **no multipliers, 0 DSP slices** |
| **Target** | AMD/Xilinx Artix-7 `xc7a35tftg256-1` on the EDGE Artix-7 board, 50 MHz |
| **Verification** | Verilog output is **bit-exact** with a Python golden model (every spike, every threshold) |

---

## 2. Why: the research gap

The starting point is the FPGA retina emulator of Phillip et al. [1]: a detailed retina model on an Artix-7 XC7A75T, at 128×128 and 200 fps.

1. **No output-rate control inside FPGA retina emulators.**
   Event cameras do regulate their event rate, by tuning biases from a host PC [2], [3] or inside the sensor [4].
   We did not find this inside an FPGA retina emulator, whose spikes feed a spiking neural network (SNN) directly.
2. **ON and OFF are treated as mirror images.**
   In biology, ON and OFF ganglion cells differ in speed, gain and adaptation [5]–[7]. The base emulator treats them symmetrically until the bipolar stage.
3. **Robustness is rarely measured after the retina.**
   Hardware retina papers usually report fidelity to a model, not whether the task that follows still works when the light changes.

> **Closest prior work, stated openly:** AEFSNN [8] adapts SNN thresholds with a homeostatic rule to filter event-camera noise, and SNNF [9] is an SNN noise filter for event sensors.
> Homeostasis is a classic neuroscience idea [10]. HOMERA does **not** claim that adaptive thresholds are new.

---

## 3. What is new in HOMERA

| Already exists | What HOMERA adds |
|---|---|
| FPGA retina emulators [1] | **On-chip self-regulation of the output spike rate**, with no PC in the loop |
| Event-rate control in sensors [2]–[4]; adaptive SNN filters [8] | **Separate ON and OFF controllers** plus **asymmetric leak**, with an ablation showing what each part contributes |
| Floating-point or multiplier-heavy retina models | **Multiplier-free** fixed-point datapath: 418 LUTs, 0 DSPs |
| Fidelity-only evaluation | **Downstream test**: digit accuracy under dim, low-contrast and noisy light |
| — | A **bit-exact verification chain**: Python model = Vivado simulation = the FPGA board (golden test over UART) |

---

## 4. Architecture

![HOMERA pipeline](docs/images/fig_block.png)

```mermaid
flowchart LR
    A[Pixel in<br/>8-bit, raster] --> B[3x3 window<br/>2 line buffers]
    B --> C[Centre-surround<br/>DoG]
    C --> D[Temporal high-pass<br/>per-pixel state in BRAM]
    D -->|hp > 0| E[ON LIF<br/>leak v/4]
    D -->|hp < 0| F[OFF LIF<br/>leak v/2]
    E --> G[ON spikes]
    F --> H[OFF spikes]
    G --> I[Frame counters]
    H --> I
    I --> J[Homeostatic controller]
    J -->|th_on| E
    J -->|th_off| F
```

### 4.1 Datapath (per interior pixel)

| Stage | Biology | Operation (integers, shifts and adds only) | Width |
|---|---|---|---|
| Centre-surround | outer plexiform layer | `sur = (3·(N+S+E+W) + NW+NE+SW+SE) >> 4`, `dog = C − sur` | 10-bit signed |
| Temporal high-pass | bipolar cells | `hpq = (dog << 4) − lpq`; `lpq += hpq >>> 2`; `hp = hpq >>> 4` | state 14-bit signed |
| ON/OFF split | ON / OFF bipolar | `in_on = max(hp, 0)`, `in_off = max(−hp, 0)` | 12-bit |
| LIF neuron | ganglion cell | `v = sat(v − (v >> LEAK) + in)`; spike if `v ≥ th`, then `v = 0` | 12-bit |
| **Asymmetry** | ON/OFF differences [5]–[7] | `LEAK_ON = 2` (keeps ¾ per frame), `LEAK_OFF = 1` (keeps ½): OFF forgets faster | — |

### 4.2 Homeostatic controller (once per frame)

```
if   spikes > R_MAX :  th = th + (th >> 3) + 1     # about +12.5 %
elif spikes < R_MIN :  th = th - (th >> 4) - 1     # about  -6.25 %
th = clamp(th, 8, 4095)
```
Raising the threshold faster than lowering it keeps the loop from oscillating.

| Switch | 0 | 1 |
|---|---|---|
| `sw_adapt` | fixed threshold (baseline) | self-regulating thresholds |
| `sw_split` | one shared threshold (ON+OFF counts) | **separate ON and OFF thresholds (HOMERA)** |
| `clear` | — | re-initialise the pixel state on the next frame |

### 4.3 Micro-architecture

| Pipeline stage | What happens |
|---|---|
| **S0** | 3×3 window from two line buffers; state-RAM read issued |
| **S1** | neuron update, state written back to RAM `{lpq, v_on, v_off}` = 38 bits × 16,384 pixels |
| **S2** | registered spike outputs |
| **S3** | frame counters and threshold update (separate stage, so RAM → neuron → controller is never one clock cycle) |

- Throughput: **1 pixel per clock**. At 50 MHz that is about 3,000 frames/s at 128×128.
- Consecutive pixels never share a state address, so there is no read-after-write hazard.
- Full specification: [`SPEC.md`](SPEC.md).

---

## 5. Board system (EDGE Artix-7)

![Board system](docs/images/fig_system.png)

| Mode | How it works |
|---|---|
| **PC mode** (SW2 = 0) | The laptop sends 128×128 frames over USB-UART. After each frame, the board returns the ON/OFF spike maps, both thresholds and the spike counts. |
| **Demo mode** (SW2 = 1) | The board replays a stored image (a built-in cat, or one you uploaded) at about 30 fps. On-chip jitter, dimming, noise and low contrast are set by switches. |

The VGA output (640×480) shows the input, the spikes, and the threshold bars. This frame was captured from the board-level simulation:

<p align="center"><img src="docs/images/fig_vga_sim.png" width="560"></p>

<details>
<summary><b>Switch, button and LED map</b></summary>

| Control | Function |
|---|---|
| SW0 | adapt (self-regulation on) |
| SW1 | split ON/OFF thresholds |
| SW2 | demo mode |
| SW3 | 7-segment shows th_off (otherwise th_on) |
| SW5:4 | demo brightness 100 / 50 / 25 / 12.5 % |
| SW7:6 | demo noise off / ±8 / ±16 / ±32 |
| SW8 | demo low contrast |
| SW9 | demo: freeze the jitter (still image) |
| SW15:14 | UART baud: 00 = 115200, 01 = 921600, 10 = 2 M, 11 = 1 M |
| Centre button | reset everything |
| Top button | clear (re-initialise the retina) |
| LED0 / 1 / 2 / 3 | heartbeat / UART RX / UART TX / demo mode |
| LED4 / 5 / 6 / 7 | adapt / split / frame toggle / host control |
| LED15:8 | spike-count bar (log scale) |
</details>

<details>
<summary><b>UART protocol</b></summary>

| Direction | Bytes | Meaning |
|---|---|---|
| PC → board | `A5 5A 01 ctrl` + 16,384 pixels | one frame (ctrl bit7 = use bits 0 adapt, 1 split, 2 clear) |
| PC → board | `A5 5A 02` | reset the retina |
| PC → board | `A5 5A 03` | ping |
| board → PC | `5A A5 81 frame ctrl th_on(2) th_off(2) n_on(2) n_off(2)` + 2048 B ON map + 2048 B OFF map + XOR | frame result (4,110 bytes) |
| board → PC | `5A A5 82` / `5A A5 83` | image stored / reset done |
| board → PC | `5A A5 84 'HOMERA' 80 01` | reply to ping |
</details>

---

## 6. Verification: how we know it is correct

![Verification flow](docs/images/fig_verify.png)

The design is written twice: once in Python ([`homera_model.py`](homera_model.py)) and once in Verilog.
Both process the same input, and **every spike (frame, x, y, ON/OFF) and every threshold must be identical**.

| Test | Where run | Result |
|---|---|---|
| Neuron unit test: 11 hand-calculated cases + 20,000 random cases | Vivado 2024.1 xsim | ALL PASSED |
| Controller unit test: 13 hand-calculated cases (band edges, clamps) | Vivado xsim | ALL PASSED |
| Full retina 32×32, 90 frames, random gaps in the pixel stream | Vivado xsim | PASS: 15,117 spikes identical |
| Full retina 128×128 cat video, 40 frames, mode switches | Vivado xsim | PASS: 64,666 spikes identical |
| Mutation check: wrong OFF leak injected on purpose | Icarus | caught at line 4 (the checker works) |
| Board top: ping, reset, 3 frames over a 2 Mbaud UART | Icarus | PASS, bit-exact replies |
| Live app vs. simulated board: golden test + live frames | Python | 40/40 and 460/460 bit-exact |
| Real board golden test over UART | EDGE Artix-7 | *pending* |

---

## 7. Results

### 7.1 A classifier keeps working when the light changes
MNIST digits [11] are turned into short jittered videos, the way N-MNIST was made [12], and fed to a 32×32 HOMERA.
A linear readout on spike counts is trained on **normal light only**, then tested under other conditions.
The test used 12,000 training and 6,000 test digits, with 3 seeds.

![MNIST accuracy](docs/images/fig_mnist_accuracy.png)

| Design | Normal | Dim (30 %) | Low contrast | Noisy (σ=20) | Dim + noisy |
|---|---|---|---|---|---|
| Best fixed threshold (25) | 88.4 | 11.5 | 12.6 | 12.3 | 11.8 |
| Adaptive, shared, symmetric leak | 87.3 | 53.5 | 63.9 | 30.3 | 15.9 |
| Adaptive, shared, asymmetric leak | 87.4 | 62.6 | 71.0 | 37.7 | 21.0 |
| Adaptive, split, symmetric leak | 87.5 | 56.7 | 66.2 | 31.8 | 16.8 |
| **HOMERA (split + asymmetric)** | 87.4 | **64.0** | **72.2** | **41.0** | **24.7** |

Both ideas help. The asymmetric leak adds **+7 to +9 points**, and the split thresholds add **+1.4 to +3.7 points**. The cost is about 1 point under normal light.

![Ablation](docs/images/fig_ablation.png)

### 7.2 Spike-rate regulation (128×128 cat video)
![Rate regulation](docs/images/fig_rate_regulation.png)

A fixed threshold drops about **10×** in dim light and floods about **6×** under noise. HOMERA keeps its spike rate near its target band.

<p align="center"><img src="docs/images/fig_spike_images.png" width="560"></p>

| Edge quality (F1) | Normal | Dim | Low contrast | Noisy |
|---|---|---|---|---|
| Fixed threshold (best on normal) | 67.6 | 16.2 | 22.0 | 29.7 (7,730 spikes/frame) |
| **HOMERA** | 67.3 | **33.6** | **35.2** | 28.6 (1,322 spikes/frame) |

### 7.3 Bit-width study
A single fractional bit in the temporal filter (F = 1) gives the same accuracy as F = 4 or F = 6. That means 3 bits per pixel could be saved.

All numbers are in [`RESULTS.md`](RESULTS.md) and `results/*.json`.

---

## 8. Hardware cost
Vivado 2024.1, `xc7a35tftg256-1`, fully implemented.

| | Retina core 128×128 | Full board design | Base paper [1] (XC7A75T) |
|---|---|---|---|
| LUTs | **418** (2 %) | 1,097 (5 %) | 3,720 |
| Flip-flops | 277 | 862 | 3,711 |
| Block RAM (36 Kb) | 19.5 | 27.5 (55 %) | 98.5 |
| DSP slices | **0** | 0 | — |
| Timing at 50 MHz | met, +3.9 ns (about 62 MHz max) | met, +4.9 ns | 83 MHz max |
| Power (Vivado estimate) | 0.124 W | 0.110 W | — |
| DRC | — | 0 violations | — |

> The base paper's retina model is richer (Gaussian filters, contrast gain control).
> The fair claim is *a simpler retina with on-chip self-regulation at a fraction of the resources*, not a better retina.

---

## 9. Repository layout
```
HOMERA_SNN_Neuromorphic_Retina/
├── Neuromorphic_SNN.srcs/
│   ├── sources_1/new/        RTL
│   │   ├── homera_top.v          retina core (top of the verified core)
│   │   ├── homera_window.v       line buffers + 3x3 window + frame flags
│   │   ├── homera_neuron.v       centre-surround, temporal high-pass, ON/OFF LIF
│   │   ├── homera_ctrl.v         homeostatic threshold rule
│   │   ├── homera_state_ram.v    per-pixel state memory (block RAM)
│   │   ├── homera_board_top.v    board top: UART protocol, demo generator, LEDs
│   │   ├── homera_uart.v         UART RX/TX, run-time baud
│   │   ├── homera_display.v      VGA 640x480 + 7-segment
│   │   └── homera_cat128.mem     built-in demo image
│   ├── sim_1/new/            testbenches (neuron, ctrl, 32x32, 128x128, board)
│   └── constrs_1/new/        homera_board.xdc (EDGE pins), homera_timing.xdc
├── Neuromorphic_SNN.xpr      Vivado project
├── scripts/                  setup_project / run_all_sims / run_reports / build_board / program_board (.tcl)
├── homera_model.py           bit-exact Python golden model
├── gen_vectors.py, check.py  make test vectors, compare RTL output
├── homera_live.py            live UART app (with a simulated board)
├── homera_protocol.py        UART packet format
├── check_board.py            check board replies against the model
├── exp_mnist.py, exp_video.py, exp_bits.py, make_figures.py   experiments
├── stimuli.py                image -> jittered video under lighting conditions
├── homera_board_top.bit      ready-to-load bitstream
├── sim_data/                 golden test vectors (t32, t128)
├── data/                     MNIST copy, cat image
├── results/  reports/        experiment results, Vivado reports
├── docs/images/              figures used in this README
├── HOMERA_Guide_and_Explainer.pdf   16-page guide + explainer
├── SPEC.md  RESULTS.md
```

---

## 10. Quick start

**Requirements:** Vivado 2024.1 (any recent version should work), Python 3.9+.
```
pip install numpy scipy scikit-learn matplotlib pillow pyserial
```
Clone to `C:\VivadoProjects\Neuromorphic_SNN`, because the testbenches read their test vectors from that path.
For a different path, edit the `DIR` parameter in `tb_homera_32.v`, `tb_homera_128.v` and `tb_homera_board.v`.

**Simulate in Vivado** (Tcl Console, project open):
```tcl
source C:/VivadoProjects/Neuromorphic_SNN/scripts/setup_project.tcl
source C:/VivadoProjects/Neuromorphic_SNN/scripts/run_all_sims.tcl
```
Then compare with the golden model:
```
python check.py          # -> [t128] PASS ... [t32] PASS ...
```

**Regenerate test vectors or re-run the experiments:**
```
python gen_vectors.py
python exp_video.py       # seconds
python exp_mnist.py       # about 15 minutes
python make_figures.py
```

**Build the board bitstream:**
```tcl
source C:/VivadoProjects/Neuromorphic_SNN/scripts/build_board.tcl
```

---

## 11. Running on the EDGE Artix-7 board
1. Put all slide switches down. Connect a VGA monitor and the USB (JTAG/UART) cable, then power on.
2. Program the board: Vivado → Hardware Manager → Open Target → Program Device → `homera_board_top.bit`
   (or `source scripts/program_board.tcl`).
3. **Check:** LED0 blinks, the 7-segment shows `0040`, and the VGA shows grey panel frames with an orange square.
4. **Demo mode:** SW0, SW1, SW2 up. The cat appears with its spikes. Dim it with SW5:4 = 11, then flip SW0 to watch the self-regulation.
5. **PC mode:** SW2 down. Run `python homera_live.py`, choose the COM port at 115200, then **Run 40-frame golden test**.

The full step-by-step procedure and troubleshooting table are in [`HOMERA_Guide_and_Explainer.pdf`](HOMERA_Guide_and_Explainer.pdf).

---

## 12. HOMERA Live app
```
python homera_live.py
```
- Send a cat, an MNIST digit, shapes or **your own image** to the board.
- Change brightness, contrast and noise with sliders, and switch adapt/split on and off.
- See the board's spikes next to a **software twin**. Every frame is checked bit by bit.
- **Run the 40-frame golden test** on the real board.
- Choose **SIMULATED BOARD** to try everything without hardware.

![HOMERA Live](docs/images/fig_ui.png)

---

## 13. Limitations and future work
- HOMERA **does not remove noise**. Under heavy noise it keeps the same quality with 6× fewer spikes. Pairing it with a spatio-temporal noise filter is the next step.
- After a noisy phase the threshold recovers slowly (about 12 frames). The recovery-speed vs. stability trade-off needs tuning.
- The lighting changes are synthetic (gain, contrast and Gaussian noise on jittered still images). Real camera data (OV7670) is planned.
- The readout is a linear classifier on spike counts, not a trained SNN. The claim is robustness, not state-of-the-art accuracy.
- The retina is simpler than [1] (no contrast gain control stage).
- Power figures are Vivado estimates, and the real-board golden test is pending.

---

## 14. References
1. P. Phillip, P. K. Nath, K. Jainwal, A. van Schaik, C. S. Thakur, "Neuromorphic Retina: An FPGA-based Emulator," arXiv:2501.08943, 2025.
2. T. Delbruck, R. Graca, M. Paluch, "Feedback control of event cameras," arXiv:2105.00409, 2021.
3. G. B. Nair, M. Milford, T. Fischer, "Enhancing Visual Place Recognition via Fast and Slow Adaptive Biasing in Event Cameras," arXiv:2403.16425, 2024.
4. R. Berner, C. Brändli, M. Zannoni, "Data rate control for event-based vision sensor," U.S. Patent 10,715,750, 2020.
5. E. J. Chichilnisky, R. S. Kalmar, "Functional asymmetries in ON and OFF ganglion cells of primate retina," J. Neurosci., 22(7):2737–2747, 2002.
6. S. Ravi, D. Ahn, M. Greschner, E. J. Chichilnisky, G. D. Field, "Pathway-specific asymmetries between ON and OFF visual signals," J. Neurosci., 2018.
7. C. Pandarinath, J. D. Victor, S. Nirenberg, "Symmetry breakdown in the ON and OFF pathways of the retina at night," J. Neurosci., 30(30):10006–10014, 2010.
8. Y. Ren et al., "AEFSNN: Adaptive Filtering Spiking Neural Network for Event-Based Sensors," Applied Sciences, 16(4):2073, 2026.
9. Y. Yang, P. K. Gopalakrishnan, C. C. Hong, A. Basu, "SNNF: An SNN-based Near-Sensor Noise Filter for Dynamic Vision Sensors," arXiv:2605.01937, 2026.
10. G. G. Turrigiano, "Homeostatic plasticity in neuronal networks: the more things change, the more they stay the same," Trends Neurosci., 22:221–227, 1999.
11. Y. LeCun, L. Bottou, Y. Bengio, P. Haffner, "Gradient-based learning applied to document recognition," Proc. IEEE, 86(11):2278–2324, 1998.
12. G. Orchard, A. Jayawant, G. K. Cohen, N. Thakor, "Converting static image datasets to spiking neuromorphic datasets using saccades," Front. Neurosci., 9:437, 2015.
13. P. Lichtsteiner, C. Posch, T. Delbruck, "A 128×128 120 dB 15 µs latency asynchronous temporal contrast vision sensor," IEEE JSSC, 43(2):566–576, 2008.
14. G. Gallego et al., "Event-based Vision: A Survey," IEEE TPAMI, 44(1):154–180, 2022.

The complete list of 21 references is in the PDF.
MNIST data © Y. LeCun and C. Cortes (copy in `data/mnist.npz`). The demo image is the public-domain "chelsea" cat from scikit-image.
Board pin locations are from the EDGE Artix-7 XDC pin details (allaboutfpga.com).

---

<div align="center">

**Ishaan Vaidya** · B.Tech Electronics & Telecommunication · Sardar Patel Institute of Technology, Mumbai

</div>
